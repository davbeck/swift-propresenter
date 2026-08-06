public import struct Foundation.URL

/// A running ProPresenter instance discovered on the local network.
public struct ProPresenterHost: Hashable, Identifiable, Sendable {
	/// The mechanism that located the host.
	public enum DiscoverySource: String, Hashable, Sendable {
		/// A ProPresenter DNS-SD service.
		case bonjour

		/// ProPresenter's multicast discovery protocol.
		case multicast

		/// The settings of a ProPresenter instance running for the current macOS user.
		case localPreferences
	}

	/// The name configured in ProPresenter's Network settings.
	public let name: String

	/// The URL to pass to ``ProPresenterClient/init(baseURL:)``.
	public let baseURL: URL

	/// The platform reported by ProPresenter, such as `mac` or `win`.
	public let platform: String

	/// The operating-system version reported by ProPresenter.
	public let osVersion: String

	/// The ProPresenter version description, such as `ProPresenter 21.4`.
	public let hostDescription: String

	/// The API version supported by ProPresenter.
	public let apiVersion: String

	/// Every mechanism that discovered this endpoint.
	public let discoverySources: Set<DiscoverySource>

	public var id: URL { baseURL }

	public init(
		name: String,
		baseURL: URL,
		platform: String,
		osVersion: String,
		hostDescription: String,
		apiVersion: String,
		discoverySources: Set<DiscoverySource>
	) {
		self.name = name
		self.baseURL = baseURL
		self.platform = platform
		self.osVersion = osVersion
		self.hostDescription = hostDescription
		self.apiVersion = apiVersion
		self.discoverySources = discoverySources
	}
}
