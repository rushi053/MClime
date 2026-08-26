import UIKit

// MARK: - AppDelegate
//
// SwiftUI apps don't strictly need a `UIApplicationDelegate`, but the
// background `URLSession` lifecycle does — specifically:
//
//   1. iOS calls `application(_:handleEventsForBackgroundURLSession:completionHandler:)`
//      when it has buffered completion events to deliver for our
//      `URLSession.background(...)`. The only place that callback can
//      live is on a `UIApplicationDelegate`.
//
//   2. The system invokes `application(_:didFinishLaunchingWithOptions:)`
//      both for normal launches *and* for background launches that
//      iOS triggers solely to flush URLSession events. We use that
//      hook to "prewarm" the `BackgroundUploadSession` — i.e. force
//      its lazy `session` property to instantiate, so the URLSession
//      delegate is registered before iOS starts calling it.
//
// The delegate is wired into the SwiftUI app via
// `@UIApplicationDelegateAdaptor` in `MclimeApp`. Everything else
// (scene management, deep links, appearance) continues to live on
// the `App` itself; this class is intentionally narrow.

final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Lazy property of `BackgroundUploadSession` builds the
        // `URLSession.background(...)` instance + delegate. iOS won't
        // deliver any background events until this URLSession is
        // alive in the process — so we touch it as early as possible.
        //
        // Safe to call on every launch, including the special
        // background-only relaunch the system does to flush events.
        Task { @MainActor in
            BackgroundUploadSession.shared.prewarm()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        // Only respond to our own session id. If the app gains other
        // background sessions in the future, each one needs to be
        // matched by id and dispatched to the right handler.
        guard identifier == BackgroundUploadSession.sessionIdentifier else {
            // Per Apple's docs, calling the completion handler is
            // mandatory — even for sessions we don't recognize.
            completionHandler()
            return
        }

        // Stash the completion handler. The session delegate's
        // `urlSessionDidFinishEvents(forBackgroundURLSession:)` fires
        // it after every queued event for this launch is delivered,
        // signaling iOS that we're ready to be put back to sleep.
        Task { @MainActor in
            BackgroundUploadSession.shared.bgEventsCompletionHandler = completionHandler
            // Re-prewarm in case the app was completely cold; the
            // `prewarm` is idempotent on subsequent calls.
            BackgroundUploadSession.shared.prewarm()
        }
    }
}
