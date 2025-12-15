import Foundation
import Network
import Observation

@Observable
public final class ProPresenterBrowser: @unchecked Sendable {
	private let queue = DispatchQueue(label: "ProPresenterBrowser")

	private let browser: NWBrowser

//	private var _connections: [NWEndpoint: BlackmagicStreamingEncoderEthernetProtocolConnection] = [:]
//
//	var connections: [BlackmagicStreamingEncoderEthernetProtocolConnection] {
//		queue.sync {
//			Array(_connections.values)
//		}
//	}

	public init() {
		let parameters = NWParameters()
		parameters.includePeerToPeer = true // optional

		let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: "_pro7proremote._tcp", domain: nil)

		self.browser = NWBrowser(for: descriptor, using: parameters)
	}

	public func search() {
		browser.stateUpdateHandler = { state in
			print("Browser state: \(state)")
		}

		browser.browseResultsChangedHandler = { results, changes in
			print("browseResultsChangedHandler: \(results.count) results")

			for change in changes {
				switch change {
				case let .added(result):
					// 1) endpoint -> service instance name/type/domain
					if case let .service(name, type, domain, interface) = result.endpoint {
						print("Found service: name=\(name) type=\(type) domain=\(domain) interface=\(String(describing: interface))")
					}

					// 2) metadata -> TXT records (if any)
					switch result.metadata {
					case let .bonjour(txtRecord):
						// txtRecord.dictionary gives [String: Data]
						print("TXT record dict: \(txtRecord.dictionary)")
					default:
						break
					}

					// 3) Resolve endpoint to get host/port for URLSession
					self.resolveEndpoint(result.endpoint)
				case .changed(old: let old, new: let new, flags: _):
//					self._connections[old.endpoint]?.cancel()
//					self._connections[old.endpoint] = nil
//
//					let connection = BlackmagicStreamingEncoderEthernetProtocolConnection(endpoint: new.endpoint)
//					self._connections[new.endpoint] = connection
//					connection.start()
					print("changed", old, new)
				case .identical, .removed:
					break
				@unknown default:
					break
				}
			}
		}

		browser.start(queue: queue)
	}

	public func stop() {
		browser.cancel()
	}

	private func resolveEndpoint(_ endpoint: NWEndpoint) {
//		DNSServiceResolve(<#T##sdRef: UnsafeMutablePointer<DNSServiceRef?>!##UnsafeMutablePointer<DNSServiceRef?>!#>, <#T##flags: DNSServiceFlags##DNSServiceFlags#>, <#T##interfaceIndex: UInt32##UInt32#>, <#T##name: UnsafePointer<CChar>!##UnsafePointer<CChar>!#>, <#T##regtype: UnsafePointer<CChar>!##UnsafePointer<CChar>!#>, <#T##domain: UnsafePointer<CChar>!##UnsafePointer<CChar>!#>, <#T##callBack: DNSServiceResolveReply!##DNSServiceResolveReply!##(DNSServiceRef?, DNSServiceFlags, UInt32, DNSServiceErrorType, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UInt16, UInt16, UnsafePointer<UInt8>?, UnsafeMutableRawPointer?) -> Void#>, <#T##context: UnsafeMutableRawPointer!##UnsafeMutableRawPointer!#>)
		
		// Create a temporary connection to resolve the endpoint
		let connection = NWConnection(to: endpoint, using: .tcp)

		connection.stateUpdateHandler = { [weak self] state in
			switch state {
			case .ready:
				// Extract host and port information
				if let remoteEndpoint = connection.currentPath?.remoteEndpoint {
					print("ProPresenter: \(remoteEndpoint.url)")
				}
				connection.cancel() // We only needed this for resolution
			case let .failed(error):
				print("Connection failed during resolution: \(error)")
				connection.cancel()
			default:
				break
			}
		}

		connection.start(queue: queue)
	}
}

extension NWEndpoint {
	var url: URL? {
		switch self {
		case let .hostPort(host, port):
			let hostString: String
			switch host {
			case let .name(hostname, _):
				hostString = hostname
			case let .ipv4(ipv4):
				hostString = ipv4.debugDescription
			case let .ipv6(ipv6):
				hostString = "[\(ipv6.debugDescription)]" // IPv6 addresses need brackets in URLs
			@unknown default:
				hostString = "unknown"
			}

			let portNumber = port.rawValue

			// Now you can create a URL for URLSession
			let urlString = "http://\(hostString):\(portNumber)"
			return URL(string: urlString)
		default:
			return nil
		}
	}
}
