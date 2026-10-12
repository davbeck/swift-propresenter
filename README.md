# swift-propresenter

A Swift client for ProPresenter's local HTTP API.

## Browse for ProPresenter

Requires macOS 26 or later. ProPresenter normally chooses its network port automatically. `ProPresenterDiscovery` continuously browses for advertised instances and validates them with ProPresenter's unversioned `/version` endpoint.

Like `NetworkBrowser`, `run` stays active until its task is cancelled, its handler throws, or the handler returns `.finish(value)`. There is no discovery duration or built-in browsing timeout.

To drive a live list, replace your UI's hosts with each snapshot:

```swift
import ProPresenter

@MainActor
func browse(update: @escaping @MainActor @Sendable ([ProPresenterHost]) -> Void) async throws {
	try await ProPresenterDiscovery().run { hosts in
		update(hosts)
	}
}
```

Snapshots are sorted by name and URL, start empty, and arrive only when the validated host list changes. Handlers are called serially and can be isolated to an actor. Cancel the task when the UI stops browsing.

To wait for the first suitable host:

```swift
let host: ProPresenterHost = try await ProPresenterDiscovery().run { hosts in
	guard let host = hosts.first(where: { $0.name == "Friday" }) else {
		return .continue
	}
	return .finish(host)
}
let client = ProPresenterClient(baseURL: host.baseURL)
```

Returning `.finish` stops the browsing session and its outstanding work before `run` returns. Each invocation creates an independent session. If the caller needs a deadline, race this operation against a separate timeout task and cancel the remaining task; timeout policy is independent of browsing.

Discovery runs these mechanisms concurrently:

- `NetworkBrowser` for `_proapiv1ws._tcp`, `_pro7proremote._tcp`, and `_pro7stagedsply._tcp` Bonjour services, including service removals.
- ProPresenter multicast packets on `224.0.0.90:18514`. Advertisements expire after 15 seconds without another packet.
- The current macOS user's local ProPresenter network preferences, refreshed every five seconds.

Candidates are revalidated every five seconds, with at most 16 validations in flight. Failed validation removes a host from the list; later successful validation restores it. The HTTP validator has its own request deadline, separate from the browsing lifetime. Endpoints discovered through multiple mechanisms merge their provenance. Bonjour removal drops that source's contribution; a host remains if another source still validates it.

A failed discovery source does not stop the others. If all network sources fail, `run` throws `ProPresenterDiscoveryError`, preserving the underlying errors. A temporarily waiting Bonjour browser remains active so it can recover.

Present the hosts for the user to choose from, or match them against a previously trusted base URL. Discovery does not authenticate an instance: devices can advertise these services and imitate `/version`. Treat discovered metadata as untrusted input.

Discovery is best-effort. Bonjour and multicast advertisements are normally link-local and do not cross routers or VLANs on their own, although network administrators can relay or reflect them between segments. They are a discovery signal, not a security boundary. This package does not scan subnets or port ranges, so an instance that advertises neither mechanism cannot be found at an unknown random port unless its settings are available to the current user on the same Mac. You can always construct `ProPresenterClient` with a manually configured, trusted base URL.

### Local network privacy and app capabilities

Apps using the package must explain their local-network access and declare the Bonjour services they browse. Because ProPresenter serves plain HTTP on local hostnames and IP addresses, the app should also declare that App Transport Security may load local resources. Add entries like these to the host app's `Info.plist`:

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
