import CoreGraphics
import Foundation
import Network
import Security

public enum InputPause: String, Codable, Sendable {
  case secureInput
}

public enum Message: Codable, Equatable, Sendable {
  case offer(UUID, String, Data)
  case accept(String, Data)
  case paired
  case levels([RemoteLevels])
  case headlessSetup(host: String, user: String, publicKey: Data)
  case inputAllowed(
    Bool, pause: InputPause? = nil, wantsInput: Bool? = nil, appName: String? = nil)
  case adjust(String, UInt8, Double)
  case ping
  case enter(Double, Edge)
  case leave(Double)
  case move(Int, Int)
  case button(Bool, Bool, Int)
  case scroll(ScrollPacket)
  case gesture(NativeGesture)
  case key(UInt16, Bool, UInt64, Bool)
  case media(Int)
  case transfer(TransferMessage)
}

public struct ScrollPacket: Codable, Equatable, Sendable {
  public let x: Int
  public let y: Int
  public let phase: Int64
  public let momentum: Int64
  public private(set) var beginTimestamp: CGEventTimestamp?
  public private(set) var liftTimestamp: CGEventTimestamp?

  // Send only the two boundaries. Their difference measures the contact
  // on one clock, even when Wi-Fi batches or delays changes in between.
  public func recordingContactTime(at timestamp: CGEventTimestamp) -> Self {
    guard timestamp > 0 else { return self }
    var result = self
    switch phase {
    case Int64(CGScrollPhase.began.rawValue):
      result.beginTimestamp = timestamp
    case Int64(CGScrollPhase.ended.rawValue), Int64(CGScrollPhase.cancelled.rawValue):
      result.liftTimestamp = timestamp
    default: break
    }
    return result
  }

  public init(x: Int, y: Int, phase: Int64 = 0, momentum: Int64 = 0) {
    self.x = x
    self.y = y
    self.phase = phase
    self.momentum = momentum
  }

  private var isScrollUpdate: Bool {
    let changed = phase == Int64(CGScrollPhase.changed.rawValue) && momentum == 0
    let coasting = phase == 0 && momentum == Int64(CGMomentumScrollPhase.continuous.rawValue)
    return (changed || coasting) && (x != 0 || y != 0)
      && (-4096...4096).contains(x) && (-4096...4096).contains(y)
  }

  fileprivate func combined(with next: ScrollPacket) -> ScrollPacket? {
    guard isScrollUpdate, next.isScrollUpdate, phase == next.phase, momentum == next.momentum,
      x.signum() == next.x.signum(), y.signum() == next.y.signum()
    else { return nil }
    let sum = ScrollPacket(x: x + next.x, y: y + next.y, phase: phase, momentum: momentum)
    return sum.isScrollUpdate ? sum : nil
  }
}

// Count travel before choosing an axis. A reversal changes displacement
// but must not erase the movement that established the gesture.
public struct ScrollTravel: Sendable {
  public private(set) var horizontal = 0
  public private(set) var vertical = 0

  public init() {}

  public var hasMotion: Bool { max(horizontal, vertical) >= 8 }
  public var isVertical: Bool { vertical > 0 && vertical * 3 >= horizontal * 2 }

  public mutating func record(_ packet: ScrollPacket) {
    guard (-4096...4096).contains(packet.x), (-4096...4096).contains(packet.y) else { return }
    horizontal += abs(packet.x)
    vertical += abs(packet.y)
  }
}

public struct FrameBuffer {
  static let limit = 16 * 1024
  private var partial = Data()
  private var initialTravel: ScrollTravel?
  private let decoder = JSONDecoder()

  private static let encoder: JSONEncoder = {
    // vx-bot/NOTE: Slash escaping can double the size of a base64 payload.
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    return encoder
  }()

  public init() {}

  static func encode(_ message: Message) throws -> Data {
    var bytes = try encoder.encode(message)
    guard bytes.count <= limit else { throw Failure.invalid }
    bytes.append(10)
    return bytes
  }

  // Initial movement can straddle reads. Keep the update that locks
  // the axis separate if merging a later bend would change that decision.
  private mutating func preservesAxis(_ packet: ScrollPacket) -> Bool {
    guard packet.phase != 0, packet.momentum == 0 else { return true }
    if packet.phase == Int64(CGScrollPhase.began.rawValue) {
      initialTravel = ScrollTravel()
    } else if packet.phase != Int64(CGScrollPhase.changed.rawValue) {
      initialTravel = nil
    }
    guard var travel = initialTravel else { return true }
    let locked = travel.hasMotion
    let vertical = travel.isVertical
    travel.record(packet)
    if locked && vertical != travel.isVertical {
      initialTravel = nil
      return false
    }
    initialTravel = travel
    return true
  }

  public mutating func receive(_ input: Data, coalescingScroll: Bool = false) throws -> [Message] {
    // vx-bot/NOTE: Decode complete frames in place. Only a frame crossing a read
    // boundary needs a copy, even when a burst arrives behind a transfer.
    var start = input.startIndex
    var result: [Message] = []
    var lastMotion: (bytes: Data, message: Message)?
    try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
      for offset in raw.indices where raw[offset] == 10 {
        let end = input.startIndex + offset
        let bytes = input[start..<end]
        guard partial.count + bytes.count <= Self.limit else { throw Failure.invalid }
        let frame = partial.isEmpty ? bytes : partial + bytes
        // vx-bot/NOTE: Stalled reads can contain repeated deltas. Reuse only
        // the original decoded motion, never the sum of earlier scroll updates.
        let message: Message
        if let lastMotion, lastMotion.bytes == frame {
          message = lastMotion.message
        } else {
          message = try decoder.decode(Message.self, from: frame)
          if coalescingScroll && end + 1 < input.endIndex {
            switch message {
            case .move, .scroll: lastMotion = (frame, message)
            default: lastMotion = nil
            }
          }
        }
        // vx-bot/NOTE: Merge only contiguous motion already in this read. Never
        // wait for a later packet or fold across a phase or direction change.
        if coalescingScroll, case .scroll(let next) = message, preservesAxis(next),
          case .scroll(let previous) = result.last, let sum = previous.combined(with: next)
        {
          result[result.count - 1] = .scroll(sum)
        } else {
          result.append(message)
        }
        partial = Data()
        start = end + 1
      }
    }
    let remaining = input[start...]
    guard partial.count + remaining.count <= Self.limit else { throw Failure.invalid }
    if !remaining.isEmpty { partial.append(remaining) }
    // Nothing in a later read can merge with an already delivered lock.
    if initialTravel?.hasMotion == true { initialTravel = nil }
    return result
  }
}

enum Failure: Error { case invalid }

@MainActor
public final class Channel {
  public static let invitationSeconds = 120
  public static let port: NWEndpoint.Port = 49284
  public var onReady: () -> Void = {}
  public var onMessage: (Message) -> Void = { _ in }
  public var onClose: (String) -> Void = { _ in }
  public private(set) var ready = false
  public private(set) var listeningPort: NWEndpoint.Port?
  private var listener: NWListener?
  private var connection: NWConnection?
  private var buffer = FrameBuffer()
  private var watchdog: Task<Void, Never>?
  private var handshake: Task<Void, Never>?
  private var last = ContinuousClock.now
  private var outstanding = 0
  private let search = DirectWiFiSearch()
  private var attemptingDirect = false
  let prefersDirectWiFi: Bool
  let coalescingScroll: Bool

  var transport: LinkTransport {
    guard ready, let path = connection?.currentPath else { return .unknown }
    return LinkTransport(
      interface: path.remoteEndpoint?.interface?.name ?? path.localEndpoint?.interface?.name)
  }

  public init(coalescingScroll: Bool = false, prefersDirectWiFi: Bool = false) {
    self.prefersDirectWiFi = prefersDirectWiFi
    self.coalescingScroll = coalescingScroll
  }

  public static func makeCode() -> String {
    let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
    return String((0..<24).map { _ in alphabet.randomElement()! })
  }
  public static func normalize(_ code: String) -> String {
    code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
  }

  private func parameters(_ code: String) throws -> NWParameters {
    let key = Self.normalize(code)
    guard key.count == 24, key.allSatisfy({ "23456789ABCDEFGHJKLMNPQRSTUVWXYZ".contains($0) }),
      let suite = tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))
    else { throw Failure.invalid }
    let tls = NWProtocolTLS.Options()
    let security = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
    sec_protocol_options_append_tls_ciphersuite(security, suite)
    let secret = Data(key.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    let identity = Data("VezhamPanel1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_add_pre_shared_key(
      security, secret as dispatch_data_t, identity as dispatch_data_t)
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.connectionTimeout = 10
    let params = NWParameters(tls: tls, tcp: tcp)
    params.allowLocalEndpointReuse = true
    params.prohibitedInterfaceTypes = [.cellular]
    return params
  }

  public func listen(
    code: String, port: NWEndpoint.Port = Channel.port, loopback: Bool = false,
    service: String? = nil, invitation: Bool = true
  )
    throws
  {
    stop()
    let params = try parameters(code)
    params.acceptLocalOnly = true
    params.includePeerToPeer = prefersDirectWiFi && service != nil && !loopback
    if loopback { params.requiredInterfaceType = .loopback }
    let server = try NWListener(using: params, on: port)
    if let service {
      server.service = NWListener.Service(
        name: service, type: LinkDiscovery.serviceType, domain: "local.")
    }
    listener = server
    server.newConnectionHandler = { [weak self, weak server] client in
      MainActor.assumeIsolated {
        guard let self, let server, self.listener === server, self.connection == nil else {
          client.cancel()
          return
        }
        self.start(client)
      }
    }
    server.stateUpdateHandler = { [weak self, weak server] state in
      MainActor.assumeIsolated {
        guard let self, let server, self.listener === server else { return }
        if case .failed = state {
          self.fail("Cannot listen. Check Local Network access and retry.")
        }
        if case .ready = state { self.listeningPort = server.port }
      }
    }
    arm(timeout: invitation ? Self.invitationSeconds : nil)
    server.start(queue: .main)
  }

  public func connect(host: String, code: String, port: NWEndpoint.Port = Channel.port) throws {
    stop()
    guard !host.isEmpty else { throw Failure.invalid }
    start(NWConnection(host: .init(host), port: port, using: try parameters(code)))
    arm(timeout: 15)
  }

  public func connect(service: String, code: String) throws {
    stop()
    let parameters = try parameters(code)
    let connect: (NWInterface?) -> Void = { [weak self] interface in
      guard let self else { return }
      let endpoint = NWEndpoint.service(
        name: service, type: LinkDiscovery.serviceType, domain: "local.", interface: interface)
      // vx-bot/NOTE: Leave a missing direct candidate on the normal LAN path.
      self.attemptingDirect = interface != nil
      parameters.includePeerToPeer = self.attemptingDirect
      self.start(NWConnection(to: endpoint, using: parameters))
      self.arm(timeout: self.attemptingDirect ? 4 : 15)
    }
    if prefersDirectWiFi {
      search.start(service: service, completion: connect)
    } else {
      connect(nil)
    }
  }

  private func arm(timeout: Int?) {
    last = .now
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, let self else { return }
        if let limit = ready ? 4 : timeout, last.duration(to: .now) > .seconds(limit) {
          if ready {
            fail("Link interrupted. Control returned to this Mac.")
          } else if listener != nil {
            fail("This pairing key expired.")
          } else {
            fail("Connection timed out. Check both Macs and try again.")
          }
          return
        }
        if ready { send(.ping) }
      }
    }
  }

  private func start(_ client: NWConnection) {
    connection = client
    if listener != nil {
      // vx-bot/NOTE: An unverified client must not monopolize a long-lived listener.
      handshake = Task { [weak self, weak client] in
        do { try await Task.sleep(for: .seconds(8)) } catch { return }
        guard let self, let client, connection === client, !ready else { return }
        connection = nil
        client.cancel()
      }
    }
    client.stateUpdateHandler = { [weak self, weak client] state in
      MainActor.assumeIsolated {
        guard let self, let client, self.connection === client else { return }
        switch state {
        case .ready:
          guard
            let tls = client.metadata(definition: NWProtocolTLS.definition)
              as? NWProtocolTLS.Metadata,
            sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata)
              .rawValue == UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)
          else {
            self.fail("Pairing authentication failed.")
            return
          }
          self.handshake?.cancel()
          self.listener?.cancel()
          self.listener = nil
          self.search.stop()
          self.ready = true
          self.last = .now
          self.receive(client)
          self.onReady()
        case .waiting where self.attemptingDirect && !self.ready:
          // vx-bot/NOTE: Allow a newly discovered peer to become reachable until the deadline.
          break
        case .waiting, .failed, .cancelled:
          if self.listener != nil, !self.ready {
            self.handshake?.cancel()
            self.connection = nil
            client.cancel()
            return
          }
          self.fail("Link closed. Check the host and pairing key.")
        default: break
        }
      }
    }
    client.start(queue: .main)
  }

  private func receive(_ client: NWConnection) {
    client.receive(minimumIncompleteLength: 1, maximumLength: FrameBuffer.limit + 1) {
      [weak self, weak client] data, _, done, error in
      MainActor.assumeIsolated {
        guard let self, let client, self.connection === client else { return }
        // vx-bot/NOTE: Have the next read waiting while AppKit handles this batch.
        // The serial main queue preserves delivery order with one pending read.
        let closed = done || error != nil
        if !closed { self.receive(client) }
        do {
          if let data {
            for message in try self.buffer.receive(data, coalescingScroll: self.coalescingScroll) {
              guard self.connection === client else { return }
              self.last = .now
              if message != .ping { self.onMessage(message) }
            }
          }
        } catch {
          self.fail("Invalid link message.")
          return
        }
        if closed, self.connection === client { self.fail("Peer disconnected.") }
      }
    }
  }

  public func send(_ message: Message) {
    guard ready, let client = connection else { return }
    guard outstanding < 128, let bytes = try? FrameBuffer.encode(message) else {
      fail("Connection too slow.")
      return
    }
    outstanding += 1
    client.send(
      content: bytes,
      completion: .contentProcessed { [weak self, weak client] error in
        MainActor.assumeIsolated {
          guard let self, let client, self.connection === client else { return }
          self.outstanding -= 1
          if error != nil { self.fail("Connection lost.") }
        }
      })
  }

  private func fail(_ message: String) {
    stop()
    onClose(message)
  }
  public func stop() {
    search.stop()
    attemptingDirect = false
    ready = false
    outstanding = 0
    handshake?.cancel()
    handshake = nil
    watchdog?.cancel()
    watchdog = nil
    listener?.cancel()
    listener = nil
    listeningPort = nil
    connection?.cancel()
    connection = nil
    buffer = FrameBuffer()
  }
}
