import Foundation
import Testing

@testable import ProPresenter

struct ProPresenterDiscoveryPacketTests {
	@Test func decodesDeviceAndIgnoresGroup() throws {
		let group = lengthDelimited(field: 1, bytes: Array("do-not-read-this-secret".utf8))
		let device = message([
			varint(field: 8, value: 1),
			lengthDelimited(field: 6, bytes: Array("ProPresenter 21.4".utf8)),
			varint(field: 2, value: 50_001),
			lengthDelimited(field: 1, bytes: Array("192.168.4.38".utf8)),
			lengthDelimited(field: 3, bytes: Array("Friday".utf8)),
		])
		let packet = Data(group + lengthDelimited(field: 2, bytes: device))

		let decoded = try ProPresenterDiscoveryPacket.decode(packet)

		#expect(decoded == ProPresenterMulticastDevice(port: 50_001))
	}

	@Test func skipsUnknownWireTypes() throws {
		let device = message([
			varint(field: 9, value: 42),
			fixed32(field: 10, value: [1, 2, 3, 4]),
			lengthDelimited(field: 1, bytes: Array("friday.local".utf8)),
			varint(field: 2, value: 1_025),
		])

		let decoded = try ProPresenterDiscoveryPacket.decode(
			Data(lengthDelimited(field: 2, bytes: device))
		)

		#expect(decoded == ProPresenterMulticastDevice(port: 1_025))
	}

	@Test func usesLastDeviceField() throws {
		let firstDevice = message([
			varint(field: 2, value: 50_001),
		])
		let lastDevice = message([
			varint(field: 2, value: 50_002),
		])
		let packet = Data(
			lengthDelimited(field: 2, bytes: firstDevice)
				+ lengthDelimited(field: 2, bytes: lastDevice)
		)

		let decoded = try ProPresenterDiscoveryPacket.decode(packet)

		#expect(decoded == ProPresenterMulticastDevice(port: 50_002))
	}

	@Test func rejectsMalformedDataAfterDevice() {
		let device = message([
			varint(field: 2, value: 50_001),
		])
		let packet = Data(lengthDelimited(field: 2, bytes: device) + [0x12, 0x05, 0x0A])

		#expect(throws: ProPresenterDiscoveryPacketError.self) {
			try ProPresenterDiscoveryPacket.decode(packet)
		}
	}

	@Test func rejectsTruncatedPackets() {
		#expect(throws: ProPresenterDiscoveryPacketError.self) {
			try ProPresenterDiscoveryPacket.decode(Data([0x12, 0x05, 0x0A]))
		}
	}

	@Test func rejectsInvalidPorts() {
		let device = message([
			lengthDelimited(field: 1, bytes: Array("192.168.4.38".utf8)),
			varint(field: 2, value: 65_536),
		])

		#expect(throws: ProPresenterDiscoveryPacketError.self) {
			try ProPresenterDiscoveryPacket.decode(Data(lengthDelimited(field: 2, bytes: device)))
		}
	}

	@Test func invalidPacketsConsumeMulticastBudgetBeforeDecoding() {
		let invalidPacket = Data([0x12, 0x05, 0x0A])
		var budget = MulticastPacketBudget(maximumPackets: 2, maximumBytes: 100)

		for _ in 0 ..< 2 {
			let wasConsumed = budget.consume(byteCount: invalidPacket.count)
			#expect(wasConsumed)
			#expect(throws: ProPresenterDiscoveryPacketError.self) {
				try ProPresenterDiscoveryPacket.decode(invalidPacket)
			}
		}

		#expect(budget.isExhausted)
		let consumedAfterExhaustion = budget.consume(byteCount: invalidPacket.count)
		#expect(!consumedAfterExhaustion)
	}
}

private func message(_ fields: [[UInt8]]) -> [UInt8] {
	fields.flatMap(\.self)
}

private func lengthDelimited(field: UInt64, bytes: [UInt8]) -> [UInt8] {
	encodeVarint(field << 3 | 2) + encodeVarint(UInt64(bytes.count)) + bytes
}

private func varint(field: UInt64, value: UInt64) -> [UInt8] {
	encodeVarint(field << 3) + encodeVarint(value)
}

private func fixed32(field: UInt64, value: [UInt8]) -> [UInt8] {
	encodeVarint(field << 3 | 5) + value
}

private func encodeVarint(_ value: UInt64) -> [UInt8] {
	var value = value
	var bytes: [UInt8] = []

	repeat {
		var byte = UInt8(value & 0x7F)
		value >>= 7
		if value != 0 {
			byte |= 0x80
		}
		bytes.append(byte)
	} while value != 0

	return bytes
}
