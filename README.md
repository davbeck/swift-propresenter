# swift-propresenter

A Swift client for ProPresenter's local HTTP API.

## Discover ProPresenter

ProPresenter normally chooses its network port automatically. `ProPresenterDiscovery` finds advertised instances and checks each result for a compatible response from ProPresenter's unversioned `/version` endpoint before returning it.

```swift
import ProPresenter

func availableProPresenters() async throws -> [ProPresenterHost] {
	try await ProPresenterDiscovery.discover()
}

@MainActor
func connect(to host: ProPresenterHost) -> ProPresenterClient {
	ProPresenterClient(baseURL: host.baseURL)
}
```

Present the discovered hosts for the user to choose from, or match them against a previously trusted base URL. Discovery does not authenticate an instance: any device on the network can advertise these services and imitate `/version`. Treat names, version strings, URLs, and other discovered metadata as untrusted input.

Discovery runs three mechanisms concurrently:

- ProPresenter multicast packets on `224.0.0.90:18514`
- `_proapiv1ws._tcp`, `_pro7proremote._tcp`, and `_pro7stagedsply._tcp` Bonjour services
- The current macOS user's local ProPresenter network preferences

The default discovery window is five seconds and can be adjusted:

```swift
let hosts = try await ProPresenterDiscovery.discover(
	for: .seconds(2),
	validationTimeout: .seconds(1)
)
```

Discovery is best-effort. Bonjour and multicast advertisements are normally link-local and do not cross routers or VLANs on their own, although network administrators can relay or reflect them between segments. They are a discovery signal, not a security boundary. This package does not scan subnets or port ranges, so an instance that advertises neither mechanism cannot be found at an unknown random port unless its settings are available to the current user on the same Mac. You can always construct `ProPresenterClient` with a manually configured, trusted base URL.

### Local network privacy and app capabilities

Apps using the package on macOS 15 or later must explain their local-network access and declare the Bonjour services they browse. Because ProPresenter serves plain HTTP on local hostnames and IP addresses, the app should also declare that App Transport Security may load local resources. Add entries like these to the host app's `Info.plist`:

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Discover and connect to ProPresenter on the local network.</string>
<key>NSBonjourServices</key>
<array>
	<string>_proapiv1ws._tcp</string>
	<string>_pro7proremote._tcp</string>
	<string>_pro7stagedsply._tcp</string>
</array>
<key>NSAppTransportSecurity</key>
<dict>
	<key>NSAllowsLocalNetworking</key>
	<true/>
</dict>
```

If the host app uses App Sandbox, enable both **Outgoing Connections (Client)** and **Incoming Connections (Server)** under Signing & Capabilities. HTTP validation and service resolution initiate connections, while multicast discovery receives UDP traffic. The corresponding entitlement entries are:

```xml
<key>com.apple.security.network.client</key>
<true/>
<key>com.apple.security.network.server</key>
<true/>
```

The Swift package cannot add Info.plist keys or entitlements to its consuming app. See Apple's [local network privacy technote](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), [`NSAllowsLocalNetworking` documentation](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking), and [App Sandbox configuration guide](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox) for deployment details.
