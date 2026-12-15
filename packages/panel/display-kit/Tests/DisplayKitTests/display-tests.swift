import DisplayKit
import Testing

@Test func vcpMessages() {
  #expect(DDC.packet(.brightness) == [0x82, 1, 0x10, 0xFD])
  #expect(DDC.packet(.brightness, value: 50) == [0x84, 3, 0x10, 0, 50, 0x9A])
  let payload: [UInt8] = [0x6E, 0x88, 2, 0, 0x12, 0, 1, 0, 0, 128]
  let reply = payload + [payload.reduce(0x50, ^)]
  #expect(DDC.parse(reply, for: .contrast)?.fraction == 0.5)
  #expect(DDC.parse(reply, for: .contrast)?.scaled(1.2) == 256)
  #expect(DDC.parse(reply, for: .brightness) == nil)
  #expect(DDC.parse(payload, for: .contrast) == nil)
  #expect(DDC.parse(payload + [0], for: .contrast) == nil)
}

@Test func ambiguousMonitorsAreNeverGuessed() {
  let a = ScreenIdentity(id: 1, name: "DELL", serial: 1, location: "A")
  let b = ScreenIdentity(id: 2, name: "Dell", serial: 2, location: "B")
  #expect(ScreenIdentity(id: 10, name: "Dell", serial: 0).match(in: [a, b]) == nil)
  #expect(ScreenIdentity(id: 10, name: "Dell", serial: 2).match(in: [a, b]) == b)
  #expect(ScreenIdentity(id: 10, name: "Dell", serial: 0, location: "A").match(in: [a, b]) == a)
  #expect(ScreenIdentity(id: 10, name: "Dell", serial: 2).match(in: [a]) == nil)
}
