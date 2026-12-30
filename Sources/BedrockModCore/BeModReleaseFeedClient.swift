import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum BeModReleaseFeedClientError: Error, Equatable, CustomStringConvertible {
    case invalidEndpoint
    case responseTooLarge
    case invalidResponse
    case httpStatus(Int)
    case crossOriginRedirect
    case transportFailure

    public var description: String {
        switch self {
        case .invalidEndpoint: return "Release feed endpoint must be an HTTPS URL with a host"
        case .responseTooLarge: return "Release feed response exceeds the size limit"
        case .invalidResponse: return "Release feed returned an invalid response"
        case .httpStatus(let status): return "Release feed returned HTTP status \(status)"
        case .crossOriginRedirect: return "Release feed redirected outside its configured HTTPS origin"
        case .transportFailure: return "Release feed request failed"
        }
    }
}

/// Rejects cross-origin and HTTPS-downgrade redirects before URLSession follows them.
/// Post-response URL checks alone are too late because the redirected request was sent already.
final class BeModSameOriginHTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let originCheck: (URL, URL) -> Bool

    init(originCheck: @escaping (URL, URL) -> Bool) {
        self.originCheck = originCheck
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let originalURL = task.originalRequest?.url,
              let destinationURL = request.url,
              originCheck(originalURL, destinationURL) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Retrieves and verifies one signed release envelope. This client does not install,
/// activate, or trust keys supplied by the feed; callers must provide a host-owned key ring.
public struct BeModReleaseFeedClient {
    public static let maximumEnvelopeBytes = 2 * 1024 * 1024

    private let session: URLSession
    // Retain the delegate for the lifetime of URLSession. URLSession's delegate
    // reference is not relied on as the ownership mechanism.
    private let redirectDelegate: BeModSameOriginHTTPSRedirectDelegate

    /// Always constructs a session whose redirect delegate rejects cross-origin
    /// and HTTPS-downgrade redirects before the redirected request is sent.
    /// Do not accept an arbitrary injected URLSession here: a caller-supplied
    /// session can silently bypass the redirect security boundary.
    public init() {
        let delegate = BeModSameOriginHTTPSRedirectDelegate(
            originCheck: Self.isSameSecureOrigin
        )
        self.redirectDelegate = delegate
        self.session = URLSession(
            configuration: .ephemeral,
            delegate: delegate,
            delegateQueue: nil
        )
    }

    public func fetchLatest(
        from endpoint: URL,
        trustedPublicKeys: [String: Data],
        minimumSequence: UInt64,
        allowedChannels: Set<String> = ["stable"]
    ) async throws -> BeModReleaseManifest {
        guard Self.isValidEndpoint(endpoint) else {
            throw BeModReleaseFeedClientError.invalidEndpoint
        }

        var request = URLRequest(url: endpoint)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw BeModReleaseFeedClientError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw BeModReleaseFeedClientError.httpStatus(http.statusCode)
            }
            guard let finalURL = response.url,
                  Self.isSameSecureOrigin(endpoint, finalURL) else {
                throw BeModReleaseFeedClientError.crossOriginRedirect
            }
            if http.expectedContentLength > Int64(Self.maximumEnvelopeBytes) {
                throw BeModReleaseFeedClientError.responseTooLarge
            }

            var data = Data()
            data.reserveCapacity(min(
                Self.maximumEnvelopeBytes,
                http.expectedContentLength > 0 ? Int(http.expectedContentLength) : 16 * 1024
            ))
            for try await byte in bytes {
                guard data.count < Self.maximumEnvelopeBytes else {
                    throw BeModReleaseFeedClientError.responseTooLarge
                }
                data.append(byte)
            }

            let envelope: BeModSignedReleaseEnvelope
            do {
                envelope = try JSONDecoder().decode(BeModSignedReleaseEnvelope.self, from: data)
            } catch {
                throw BeModReleaseFeedClientError.invalidResponse
            }
            return try BeModReleaseManifestVerifier.verify(
                envelope: envelope,
                trustedPublicKeys: trustedPublicKeys,
                minimumSequence: minimumSequence,
                allowedChannels: allowedChannels
            )
        } catch let error as BeModReleaseFeedClientError {
            throw error
        } catch let error as BeModReleaseVerificationError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BeModReleaseFeedClientError.transportFailure
        }
    }


    /// Fetches through the persistent trust store. This is the preferred path:
    /// key rotation/revocation and the per-channel anti-replay sequence are
    /// applied atomically only after the envelope signature and manifest validate.
    public func fetchLatest(
        from endpoint: URL,
        trustStore: BeModReleaseTrustStore,
        allowedChannels: Set<String> = ["stable"],
        commitSequence: Bool = true
    ) async throws -> BeModReleaseManifest {
        guard Self.isValidEndpoint(endpoint) else {
            throw BeModReleaseFeedClientError.invalidEndpoint
        }

        var request = URLRequest(url: endpoint)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw BeModReleaseFeedClientError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw BeModReleaseFeedClientError.httpStatus(http.statusCode)
            }
            guard let finalURL = response.url,
                  Self.isSameSecureOrigin(endpoint, finalURL) else {
                throw BeModReleaseFeedClientError.crossOriginRedirect
            }
            if http.expectedContentLength > Int64(Self.maximumEnvelopeBytes) {
                throw BeModReleaseFeedClientError.responseTooLarge
            }

            var data = Data()
            data.reserveCapacity(min(
                Self.maximumEnvelopeBytes,
                http.expectedContentLength > 0 ? Int(http.expectedContentLength) : 16 * 1024
            ))
            for try await byte in bytes {
                guard data.count < Self.maximumEnvelopeBytes else {
                    throw BeModReleaseFeedClientError.responseTooLarge
                }
                data.append(byte)
            }

            let envelope: BeModSignedReleaseEnvelope
            do {
                envelope = try JSONDecoder().decode(BeModSignedReleaseEnvelope.self, from: data)
            } catch {
                throw BeModReleaseFeedClientError.invalidResponse
            }
            return try trustStore.verifyRelease(envelope, allowedChannels: allowedChannels, commitSequence: commitSequence)
        } catch let error as BeModReleaseFeedClientError {
            throw error
        } catch let error as BeModReleaseVerificationError {
            throw error
        } catch let error as BeModReleaseTrustError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BeModReleaseFeedClientError.transportFailure
        }
    }

    static func isValidEndpoint(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host != nil &&
        url.user == nil && url.password == nil && url.fragment == nil
    }

    static func isSameSecureOrigin(_ requested: URL, _ final: URL) -> Bool {
        guard isValidEndpoint(final),
              requested.host?.lowercased() == final.host?.lowercased() else {
            return false
        }
        let requestedPort = requested.port ?? 443
        let finalPort = final.port ?? 443
        return requestedPort == finalPort
    }
}
