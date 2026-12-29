# Atom

The lightweight & delightful networking library.

Atom is a lightweight networking library built on top of `URLSession`. It simplifies decoding responses into models, refreshing access tokens, and applying authorization headers on behalf of the client. It takes advantage of Swift features such as default protocol implementations, generics, and `Decodable` to make it easy to integrate and use in an existing project. Atom supports any endpoint, provides strict URL host and path validation, and includes comprehensive [documentation](https://htmlpreview.github.io/?https://github.com/AlaskaAirlines/atom/blob/master/Documentation/index.html) and an example application to eliminate guesswork.


## Features
- [x] Simple to set up, easy to use & efficient
- [x] Supports any endpoint
- [x] Supports Multipath TCP configuration
- [x] Handles object decoding from data returned by the service
- [x] Handles token refresh
- [x] De-duplicates identical in-flight GET requests
- [x] Serves responses from a cache you supply and own, opted in per endpoint, off by default
- [x] Downloads files directly to disk using async/await or a completion handler
- [x] Caches [shared and user-specific files](#file-caching) across app launches
- [x] Supports composable plugins wrapped around request execution
- [x] Fails fast, with a typed error, when the device has no network path, once `ConnectivityPlugin` is installed
- [x] Handles and applies authorization headers on behalf of the client
- [x] Handles URL host validation
- [x] Handles URL path validation
- [x] Complete [Documentation](https://htmlpreview.github.io/?https://github.com/AlaskaAirlines/atom/blob/master/Documentation/index.html)


## Requirements
* iOS 17.0+
* Xcode 16.0+
* Swift 6.0+

## Installation

### Swift Package Manager

The [Swift Package Manager](https://swift.org/package-manager/) is a tool for automating the distribution of Swift code and is integrated into the `swift` compiler.

Once you have your Swift package set up, adding Atom as a dependency is as easy as adding it to the `dependencies` value of your `Package.swift`.

If you are using Xcode, adding Atom as a dependency is even easier. First, select your application, then your application project. Once you see **Swift Packages** tab at the top of the Project Editor, click on it. Click `+` button and add the following URL:

`https://github.com/alaskaairlines/atom/`

At this point, you can configure your project to use either a branch or a tagged version of the package.

## Usage

[Downloading a file](#downloading-a-file) · [File caching](#file-caching) · [Response caching](#response-caching) · [Plugins](#plugins) · [Authentication](#authentication)
Getting started is easy. First, create an instance of Atom.

```swift
let atom = Atom()
```

In the above example, the default configuration will be used. This configuration sets up URLSession to use an ephemeral session and ensures that the data returned by the service is available on the main thread when calling completion-based APIs.

When using async/await APIs, Atom does not guarantee main-thread execution. Use actor isolation as appropriate, or apply the `@MainActor` attribute to a function or an entire type (e.g., `ViewModel`) when working with UI state.


Every endpoint must conform to the `Requestable` protocol. The protocol provides default implementations for its requirements, except for `func baseURL() throws(AtomError) -> BaseURL`. See [documentation](https://htmlpreview.github.io/?https://github.com/AlaskaAirlines/atom/blob/master/Documentation/index.html) for more information.

```swift
extension Seatmap {
    enum Endpoint: Requestable {
        case refresh

        func baseURL() throws(AtomError) -> BaseURL {
            try BaseURL(host: "api.alaskaair.net")
        }
    }
}
```

Atom offers methods that return fully decoded models, raw data, or a status indicating the success or failure of a request.

```swift
typealias Endpoint = Seatmap.Endpoint

let seatmap = try await atom.enqueue(Endpoint.refresh).resume(expecting: Seatmap.self)

```

The above example demonstrates how to use `resume(expecting:)` function to get a fully decoded `Seatmap` model object.

When you need a response header as well as the model, for example a `Date` or an `ETag`, use `resume(decoding:)` instead. It returns a `DecodedResponse`, which carries the decoded `model` and the `AtomResponse` it was decoded from.

```swift
let decoded = try await atom.enqueue(Endpoint.refresh).resume(decoding: Seatmap.self)

let seatmap = decoded.model
let servedAt = decoded.response.httpResponse?.value(forHTTPHeaderField: "Date")
```

Both functions decode through the same path, so a malformed payload throws `AtomError.decoder(_)` from either one, and a per-call `decoder:` argument behaves the same way. `resume(expecting:)` remains the shorter way to ask for just the model. There is a completion-based `resume(decoding:completion:)` as well.

For more information, please see [documentation](https://htmlpreview.github.io/?https://github.com/AlaskaAirlines/atom/blob/master/Documentation/index.html).

### Request de-duplication

When several parts of your app ask for the same resource at once, Atom collapses those identical `GET` requests into a single network call. The first caller starts the request; any caller that arrives while it is still in flight waits for that same result instead of firing a second call. Every caller then receives the same response - or the same error, if it fails.

De-duplication applies to `GET` requests only. Requests using any other HTTP method always execute on their own, since combining them would not be safe.

It is on by default. To opt a specific endpoint out, set `allowsDeduplication` to `false`:

```swift
extension Seatmap {
    enum Endpoint: Requestable {
        case refresh

        func baseURL() throws(AtomError) -> BaseURL {
            try BaseURL(host: "api.alaskaair.net")
        }

        var allowsDeduplication: Bool { false }
    }
}
```

For data requests, Atom matches the HTTP method and URL, including query items, before authorization. If two requests to the same URL can return different data based on headers or the signed-in user, set `allowsDeduplication` to `false` for that endpoint.

For downloads, Atom compares requests after authorization. It also considers the request headers, session cookies, cookie handling and the user session for non-shared downloads. Callers sharing a download receive the same file. Cancelling one caller does not cancel the shared transfer.

De-duplication applies only while a request is in progress. Caching allows a later request to reuse a previous result.

### Downloading a file

Use `download()` to download a file directly to disk with the same Atom instance you use for data requests. The Example app uses `ImageEndpoint.photo` to download an image. The returned `AtomDownload` includes the file location and HTTP response.

```swift
let download = try await atom.enqueue(ImageEndpoint.photo).download()

let fileURL = download.fileURL
let statusCode = download.statusCode
let isCached = download.isCachedData
```

You can also use a completion handler. Atom calls it on the dispatch queue configured for the service.

```swift
atom.enqueue(ImageEndpoint.photo).download { result in
    switch result {
    case .success(let download):
        print(download.fileURL)

    case .failure(let error):
        print(error)
    }
}
```

Atom owns the file. Several callers may receive the same file, so treat it as read-only. If you need to keep or modify it, copy it to a location your app manages. Atom cleans up its downloads on a subsequent launch. Files associated with a user session can be removed sooner, when the user signs out.

Use a `.default` or `.ephemeral` session. Downloads on a `.background` session fail with `AtomError.session`. An HTTP status outside `200...299`, including `304 Not Modified`, results in `AtomError.response`.

### Caching

Caching is disabled by default. You can enable either cache or use both with the same Atom instance.

| Method | Configure on the service | Set on the endpoint | What determines when a cached item expires |
| --- | --- | --- | --- |
| `resume()` | Supply a `URLCache` | `caching` | The [response caching](#response-caching) policy and HTTP headers |
| `download()` | Install `FileCachePlugin` | `fileCaching` | The [file cache](#file-caching) expiration interval |

Downloads ignore `URLCache` and `Requestable.caching`. Clearing one cache leaves the other intact.

### File caching

Keep a reference to the file cache so you can remove files and manage the user session. Use one `FileCachePlugin` per cache directory and share it across features.

```swift
let fileCache = FileCachePlugin()

let configuration = ServiceConfiguration(
    plugins: [fileCache, ConnectivityPlugin()]
)

let atom = Atom(serviceConfiguration: configuration)
```

If your service already uses authentication and a response cache, keep those settings. For example, with your existing `authenticationMethod` and `responseCache`, configure the same Atom instance as follows.

```swift
let configuration = ServiceConfiguration(
    authenticationMethod: authenticationMethod,
    cache: responseCache,
    plugins: [fileCache, ConnectivityPlugin()]
)

let atom = Atom(serviceConfiguration: configuration)
```

**Plugin order matters.** Place `FileCachePlugin` before `ConnectivityPlugin` to make cached files available offline. If the file is missing or expired, the request continues to the next plugin. Place plugins that change the URL or request headers before the file cache.

#### Choosing who can reuse a file

`requiresAuthorization` determines whether Atom applies the configured credentials when it sends a request. `fileCaching` determines who can reuse the downloaded file.

| `FileCaching` | Behavior | Example |
| --- | --- | --- |
| `.disabled` | Download the file without adding it to the cache. This is the default. | A document that must be requested each time |
| `.shared` | Keep the file available across sign-ins, including while signed out. | A destination image |
| `.user` | Reuse the file only during the current user session. Remove it at sign-out. | A profile photo |

In this example, the service requires authorization for both images. Configure [authentication](#authentication) on the service before requesting either one.

```swift
enum PhotoEndpoint: Requestable {
    case destination
    case profile

    var requiresAuthorization: Bool { true }

    var fileCaching: FileCaching {
        switch self {
        case .destination:
            .shared

        case .profile:
            .user
        }
    }

    func baseURL() throws(AtomError) -> BaseURL {
        try BaseURL(host: "api.example.com")
    }

    func path() throws(AtomError) -> URLPath {
        switch self {
        case .destination:
            try URLPath("/destinations/SEA/photo")

        case .profile:
            try URLPath("/me/photo")
        }
    }
}
```

When another guest signs in and requests the same Seattle photo, Atom can return the cached file. The guest's profile photo is downloaded separately, even though both guests use the same `/me/photo` URL.

**A cache hit skips authorization.** Use `.shared` only when anyone using the app may see the file, including a signed-out guest. Use `.disabled` if the service needs to verify access on every request. Without an active user session, a `.user` download still goes through the usual request process, but Atom skips the file cache.

#### Signing in and out

The app supplies a `UUID` for each sign-in. Save it alongside the credentials and begin the session before requesting user-specific files.

```swift
let identifier = UUID()

// Save the identifier with the user's credentials.
await fileCache.beginUserSession(identifier: identifier)
```

Keep the same identifier when refreshing an access token. At launch, restore the identifier only if the app restores the same signed-in session.

```swift
if let identifier = savedSessionIdentifier {
    await fileCache.beginUserSession(identifier: identifier)
} else {
    try await fileCache.endUserSession()
}
```

At sign-out, remove the credentials and saved identifier, then finish cleanup before another guest signs in.

```swift
try await fileCache.endUserSession()
```

This removes the user's cached files and the files Atom returned during that session for `.user` and `.disabled` downloads. Pending downloads for that session fail when they finish. Shared files remain available.

If removal fails, the session has ended. Handle the error and call `endUserSession()` again to retry cleanup. Generate a new identifier at the next sign-in, even for the same guest.

Clear any images or files your app has loaded or copied separately. If you also cache data responses, [clear those at sign-out](#authenticated-services).

#### What gets cached

Atom caches `GET` downloads with an HTTP status of `200`. It skips responses with `Cache-Control: no-store`, partial responses such as `206`, and files larger than the configured capacity. An oversized file is still returned to the caller.

Atom matches the URL, including query items, and request headers. For `.user` files, it also matches the session identifier. Changing the image width in the URL creates a separate entry. Refreshing a bearer token does not.

`Authorization`, `Proxy-Authorization` and `Cookie` are excluded from the cache key. If a cookie selects different versions of a file within the same session, use `.disabled` or identify the version in the URL. Atom disables automatic cookie handling for `.shared` downloads that don't require authorization.

A file returned by `FileCachePlugin` has `isCachedData` set to `true`, a status code of `200` and the original `Content-Type`, if available. Other response headers are not stored.

#### Capacity and expiration

The defaults are 100 MB and seven days. To change them, set the capacity in bytes and expiration interval in seconds when creating the plugin.

```swift
let fileCache = FileCachePlugin(
    capacity: 50_000_000,
    expiresAfter: 24 * 60 * 60
)
```

- Expiration starts when the file is stored. Reading it updates its last access date without extending its lifetime.
- Atom returns an unexpired file without contacting the service. Once it expires, the next request downloads it again. The file cache does not revalidate files or use HTTP `max-age` to set their lifetime.
- Shared and user-specific files count toward the same limit. When the cache exceeds that limit, Atom removes the least recently used files first, aiming for 90% of capacity.
- The limit applies to cached copies. Files returned to callers are stored separately.

#### Removing cached files

```swift
// Remove the current user's profile photo.
try await fileCache.remove(for: PhotoEndpoint.profile)

// Check the size of the remaining cached files, in bytes.
let byteCount = await fileCache.currentByteCount

// Remove all cached files, including shared files.
await fileCache.removeAll()
```

Removing a cached file leaves copies already returned to callers in place. It also prevents a transfer that started before removal from adding the file back to the cache. Clearing the cache does not end the user session or cancel downloads in progress.

To try this in the Example app, open **Downloads** and tap **Download Image**. Tap **Download Again** and check that **Source** changes from **Network** to **File Cache**. Tap **Remove from Cache** to request the image from the service again on the next download.


### Response caching

Atom only serves a cached response when **both** of these are true:

1. The app provides a `URLCache`.
2. The endpoint opts into caching.

If either is missing, the request goes to the service.

```swift
let responseCache = URLCache(
    memoryCapacity: 10_000_000,
    diskCapacity: 0,
    directory: nil
)

let configuration = ServiceConfiguration(cache: responseCache)
```

Then opt endpoints in individually:

```swift
var caching: ResponseCaching { .whileCacheFresh }
```

There are three options:

| Case | Behavior |
| --- | --- |
| `.disabled` | Always call the service. This is the default. |
| `.revalidatingWithService` | Always call the service, but reuse the stored body when the service returns `304`. |
| `.whileCacheFresh` | Use the cached response while the service says it is fresh. |

#### Authenticated services

Use a memory-only cache:

```swift
diskCapacity: 0
```

`URLCache` does not safely separate responses by `Authorization` on its own, so clear the cache when the guest signs out:

```swift
responseCache.removeAllCachedResponses()
```

If the app has its own persistent store, clear that too.

#### Pull to refresh

Be careful with `.whileCacheFresh`.

A user can pull to refresh and still get the cached response without the service being called.

For a forced refresh, use `.disabled` for that request or use `.revalidatingWithService` when every refresh must reach the service.

#### App-managed freshness

If the app already persists data and decides when it is stale, avoid `.whileCacheFresh`.

The two freshness policies stack:

```text
app refresh interval + HTTP cache freshness
```

That can make displayed data older than the app intended.

Use `.revalidatingWithService` when the app needs its own maximum-age rule to hold.

For apps that already own persistence and freshness, `cache: nil` is often the simplest and safest choice.

### Plugins

A plugin wraps request execution. It receives the request and a `next` handler, and may inspect or replace the request, refuse it outright, or reclassify whatever comes back. Plugins run in the order they are listed, the first one outermost, and they run outside de-duplication and authorization, so a plugin that refuses a request never wakes a token refresh.

No plugins are installed by default. Add one to the configuration:

```swift
let atom = Atom(
    serviceConfiguration: ServiceConfiguration(plugins: [ConnectivityPlugin()])
)
```

#### Connectivity

`ConnectivityPlugin` refuses a request once the device has settled into having no usable network path. An offline app then fails in milliseconds with a typed error, instead of waiting out a transport timeout.

```swift
do {
    let seatmap = try await atom.enqueue(Endpoint.refresh).resume(expecting: Seatmap.self)
} catch .connectivity {
    presentOfflineBanner()
} catch {
    presentGenericFailure()
}
```

Two rules keep the plugin from refusing a request it should have sent.

* A path Atom cannot confidently classify always allows the call. A monitor that has not reported yet never gates.
* A path must stay unsatisfied for a settling window, three seconds by default, before anything is refused. A Wi-Fi to cellular handoff briefly reports an unsatisfied path on a perfectly healthy device. That transient runs to roughly two seconds. A window that is too long only means the first few seconds of a real outage fail at the transport, the way version 4 did. A window that is too short tells a connected user they have no network, which is the worse answer.

A satisfied path is never treated as permission. Captive portals and split tunnel VPNs report one while every request fails, so the plugin only ever acts on the reliable signal, which is the absence of a route.

The default monitor is `PathMonitor`, built on `NWPathMonitor`. It starts on the first request rather than at initialization. If your app already owns a monitor, conform it to `ConnectivityMonitoring` and pass it in, so the process does not run two:

```swift
ConnectivityPlugin(monitor: AppNetworkMonitor())
```

#### Writing a custom plugin

Conform to `AtomPlugin` and implement `send(_:next:)` for data requests. To handle downloads, also implement `download(_:next:)`. By default, Atom forwards downloads to the next handler.

```swift
struct LoggingPlugin: AtomPlugin {
    func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
        let started = ContinuousClock().now

        defer {
            print("\(requestable) took \(started.duration(to: ContinuousClock().now))")
        }

        return try await next(requestable)
    }
}
```

Calling `next` runs the rest of the pipeline. Returning or throwing without calling it short circuits the request.

A plugin may also answer a request itself, the way a cache would, by returning its own `AtomResponse`:

```swift
struct CachePlugin: AtomPlugin {
    func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
        if let cached = cache.data(for: requestable) {
            return AtomResponse(data: cached, statusCode: 200)
        }

        return try await next(requestable)
    }
}
```

A plugin that answers a request short circuits everything below it, so de-duplication, authorization and the transport never run for that call.

### Authentication

Atom can be configured to apply authorization headers on behalf of the client. It supports both `Basic` and `Bearer` authentication methods. When properly configured, Atom will automatically refresh tokens for the client if it determines that the access token has expired.

However, if the token refresh attempt fails, all subsequent network calls will fail.

#### Basic authentication

You can configure Atom to apply `Basic` authorization header like this:

```swift
let atom: Atom = {
    let credential = BasicCredential(password: "password", username: "username")
    let basic = AuthenticationMethod.basic(credential)
    let configuration = ServiceConfiguration(authenticationMethod: basic)

    return Atom(serviceConfiguration: configuration)
}()

```

An existing implementation can be extended by conforming and implementing `BasicCredentialConvertible` protocol. A hypothetical configuration can look something like this:

```swift
actor CredentialManager {
    private(set) var username = String()
    private(set) var password = String()

    static let shared = CredentialManager()
    private init() {}

    func update(username aUsername: String) {
        username = aUsername
    }

    func update(password aPassword: String) {
        password = aPassword
    }
}

extension CredentialManager: BasicCredentialConvertible {
    var basicCredential: BasicCredential {
        .init(password: password, username: username)
    }
}

let atom: Atom = {
    let basic = AuthenticationMethod.basic(CredentialManager.shared.basicCredential)
    let configuration = ServiceConfiguration(authenticationMethod: basic)

    return Atom(serviceConfiguration: configuration)
}()

```

Once configured, Atom will combine username and password into a single string `username:password`, encode the result using base 64 encoding algorithm and apply it to a request as a `Authorization: Basic TGlmZSBoYXMgYSBtZWFuaW5nLg==` header key-value.

#### Bearer authentication
You can configure Atom to apply a `Bearer` authorization header. Here is an example:

```swift
final class TokenManager: TokenCredentialWritable {
    var tokenCredential: TokenCredential {
    	// Read values from the keychain.
        get { keychain.tokenCredential() }
        
        // Save new value to the keychain.  
        set { keychain.save(tokenCredential: newValue)  }
    }
}

func makeAtom() throws -> Atom {
    let endpoint = try AuthorizationEndpoint(host: "api.alaskaair.net", path: "/oauth2")
    let clientCredential = ClientCredential(id: "client-id", secret: "client-secret")
    let tokenManager = TokenManager()

    let bearer = AuthenticationMethod.bearer(endpoint, clientCredential, tokenManager)
    let configuration = ServiceConfiguration(authenticationMethod: bearer)

    return Atom(serviceConfiguration: configuration)
}
```

The setup is hopefully easy to understand. Atom requires a few pieces of information from the client:

1. Authorization endpoint - Atom needs to know where to call to get a new token.
2. Client credentials - Atom needs access to client id and client secret to get a new token.
3. Token credential writable - Atom will pass newly obtained credentials to a client for safe storage.

Once configured, Atom will apply authorization header to a request as `Authorization: Bearer ...` header key-value.

**NOTE:** Please ensure that any type conforming to `TokenCredentialWritable` writes and reads keychain values in a thread-safe manner. The successful token refresh depends on being able to read the new token credential value after it has been saved to the keychain following a refresh.

Also, Atom will only decode token credential from a JSON object returned in this form:

```json
{
    "access_token": "2YotnFZFEjr1zCsicMWpAA",
    "expires_in": 3600,
    "refresh_token": "tGzv3JOkF0XG5Qx2TlKWIA"
}
```

The above response is in accordance with [RFC 6749, section 1.5](https://tools.ietf.org/html/rfc6749#section-1.5).

**NOTE:** In a high-throughput scenario where the client enqueues a large number of network calls, it’s best practice to adjust the token’s expiration time to account for the service timeout. If your `ServiceTimeout` is set to the default of 30 seconds, configure `TokenCredentialWritable` to subtract those 30 seconds from the token’s expiration time. This ensures every enqueued call has at least 30 seconds to complete before the token expires.

For more information and an Atom usage example, please see [documentation](https://htmlpreview.github.io/?https://github.com/AlaskaAirlines/atom/blob/master/Documentation/index.html) and the provided Example application.

## Communication
* If you found a bug, open an issue.
* If you have a feature request, open an issue.
* If you want to contribute, submit a pull request.

## Authors
* [Michael Babiy](https://github.com/michaelbabiy)
