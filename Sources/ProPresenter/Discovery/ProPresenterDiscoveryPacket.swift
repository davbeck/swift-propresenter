import Foundation

struct ProPresenterMulticastDevice: Equatable, Sendable {
	var port: UInt16
}

enum ProPresenterDiscoveryPacketError: Swift.Error {
	case invalidFieldNumber
	case invalidPort
	case missingDevice
	case missingPort
	case truncated
	case unsupportedWireType(UInt64)
	case varintOverflow
}

enum ProPresenterDiscoveryPacket {
	/// Decodes `rv.data.ProLink.ZeroConfig.MulticastPacket` without reading its
	/// group field, which can contain a secret. Only the API port is needed; the
	/// datagram's remote endpoint is authoritative for the host, and `/version`
	/// is authoritative for all other metadata.
	static func decode(_ data: Data) throws -> ProPresenterMulticastDevice {
		var reader = ProtobufReader(data)
		var device: ProPresenterMulticastDevice?

		while let field = try reader.nextField() {
			if field.number == 2 {
				guard field.wireType == 2 else {
					throw ProPresenterDiscoveryPacketError.unsupportedWireType(field.wireType)
				}

				device = try decodeDevice(reader.readLengthDelimited())
				continue
			}

			try reader.skip(wireType: field.wireType)
		}

		guard let device else {
			throw ProPresenterDiscoveryPacketError.missingDevice
		}

		return device
	}

	private static func decodeDevice(_ bytes: ArraySlice<UInt8>) throws -> ProPresenterMulticastDevice {
		var reader = ProtobufReader(bytes)
		var port: UInt64?

		while let field = try reader.nextField() {
			switch (field.number, field.wireType) {
			case (2, 0):
				port = try reader.readVarint()
			default:
				try reader.skip(wireType: field.wireType)
			}
		}

		guard let port else {
			throw ProPresenterDiscoveryPacketError.missingPort
		}
		guard let port = UInt16(exactly: port), port > 0 else {
			throw ProPresenterDiscoveryPacketError.invalidPort
		}

		return ProPresenterMulticastDevice(port: port)
	}
}

private struct ProtobufReader {
	struct Field {
		var number: UInt64
		var wireType: UInt64
	}

	private let bytes: [UInt8]
	private var index = 0

	init(_ data: Data) {
		self.bytes = Array(data)
	}

	init(_ bytes: ArraySlice<UInt8>) {
		self.bytes = Array(bytes)
	}

	mutating func nextField() throws -> Field? {
		guard index < bytes.endIndex else { return nil }

		let key = try readVarint()
		let number = key >> 3
		guard number > 0 else {
			throw ProPresenterDiscoveryPacketError.invalidFieldNumber
		}

		return Field(number: number, wireType: key & 0x07)
	}

	mutating func readVarint() throws -> UInt64 {
		var result: UInt64 = 0

		for byteIndex in 0 ..< 10 {
			guard index < bytes.endIndex else {
				throw ProPresenterDiscoveryPacketError.truncated
			}

			let byte = bytes[index]
			index += 1

			if byteIndex == 9, byte > 1 {
				throw ProPresenterDiscoveryPacketError.varintOverflow
			}

			result |= UInt64(byte & 0x7F) << UInt64(byteIndex * 7)
			if byte & 0x80 == 0 {
				return result
			}
		}

		throw ProPresenterDiscoveryPacketError.varintOverflow
	}

	mutating func readLengthDelimited() throws -> ArraySlice<UInt8> {
		let length = try readVarint()
		guard let count = Int(exactly: length), count <= 65_535 else {
			throw ProPresenterDiscoveryPacketError.truncated
		}
		guard count <= bytes.endIndex - index else {
			throw ProPresenterDiscoveryPacketError.truncated
		}

		defer { index += count }
		return bytes[index ..< index + count]
	}

	mutating func skip(wireType: UInt64) throws {
		switch wireType {
		case 0:
			_ = try readVarint()
		case 1:
			try advance(by: 8)
		case 2:
			_ = try readLengthDelimited()
		case 5:
			try advance(by: 4)
		default:
			throw ProPresenterDiscoveryPacketError.unsupportedWireType(wireType)
		}
	}

	private mutating func advance(by count: Int) throws {
		guard count <= bytes.endIndex - index else {
			throw ProPresenterDiscoveryPacketError.truncated
		}

		index += count
	}
}
