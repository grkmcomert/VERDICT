import Flutter
import UIKit
import WebKit
import Firebase
import UserNotifications
import StoreKit
import google_mobile_ads

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if FirebaseApp.app() == nil {
      FirebaseApp.configure()
    }
    UNUserNotificationCenter.current().delegate = self
    application.registerForRemoteNotifications()
    GeneratedPluginRegistrant.register(with: self)

    // Register the native ad factory
    let nativeAdFactory = NativeAdFactoryExample()
    FLTGoogleMobileAdsPlugin.registerNativeAdFactory(self, factoryId: "adFactoryExample", nativeAdFactory: nativeAdFactory)


    if let controller = window?.rootViewController as? FlutterViewController {
      let cookieChannel = FlutterMethodChannel(name: "com.grkmcomert.unfollowerscurrent/cookie", binaryMessenger: controller.binaryMessenger)
      cookieChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
        if call.method == "getCookies" {
          guard let args = call.arguments as? [String:Any], let urlString = args["url"] as? String, let url = URL(string: urlString) else {
            result(FlutterError(code: "INVALID_ARGS", message: "missing url", details: nil))
            return
          }
          let host = url.host ?? ""
          let store = WKWebsiteDataStore.default().httpCookieStore
          store.getAllCookies { cookies in
            var filtered = cookies.filter { cookie in
              return cookie.domain.contains(host) || host.contains(cookie.domain)
            }

            if filtered.isEmpty {
              filtered = cookies.filter { $0.domain.contains("instagram") || $0.domain.contains("instagram.com") }
            }
            let pairs = filtered.map { "\($0.name)=\($0.value)" }
            let cookieHeader = pairs.joined(separator: "; ")
            print("[com.grkmcomert.unfollowerscurrent/cookie] host: \(host) cookies: \(cookieHeader)")
            result(cookieHeader)
          }
        } else if call.method == "setCookies" {
          // Writes cookies refreshed by the app's own HTTP requests back into
          // the WebView store so both sides keep the same session.
          let args = call.arguments as? [String: Any]
          let cookies = args?["cookies"] as? [String: String] ?? [:]
          let store = WKWebsiteDataStore.default().httpCookieStore
          let group = DispatchGroup()
          for (name, value) in cookies where !name.isEmpty && !value.isEmpty {
            var props: [HTTPCookiePropertyKey: Any] = [
              .name: name,
              .value: value,
              .domain: ".instagram.com",
              .path: "/",
              .secure: "TRUE",
              .expires: Date().addingTimeInterval(365 * 24 * 60 * 60),
            ]
            if name == "sessionid" {
              props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
            }
            guard let cookie = HTTPCookie(properties: props) else { continue }
            group.enter()
            store.setCookie(cookie) { group.leave() }
          }
          group.notify(queue: .main) { result(true) }
        } else if call.method == "clearCookies" {
          let dataStore = WKWebsiteDataStore.default()
          dataStore.httpCookieStore.getAllCookies { cookies in
            let group = DispatchGroup()
            for cookie in cookies {
              group.enter()
              dataStore.httpCookieStore.delete(cookie) {
                group.leave()
              }
            }
            group.notify(queue: .main) {
              let types = WKWebsiteDataStore.allWebsiteDataTypes()
              dataStore.removeData(ofTypes: types, modifiedSince: Date(timeIntervalSince1970: 0)) {
                result(true)
              }
            }
          }
        } else {
          result(FlutterMethodNotImplemented)
        }
      }

      let reviewChannel = FlutterMethodChannel(name: "com.grkmcomert.unfollowerscurrent/review", binaryMessenger: controller.binaryMessenger)
      reviewChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
        if call.method == "requestReview" {
          DispatchQueue.main.async {
            if #available(iOS 14.0, *) {
              if let scene = UIApplication.shared.connectedScenes
                  .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                SKStoreReviewController.requestReview(in: scene)
              } else {
                SKStoreReviewController.requestReview()
              }
            } else {
              SKStoreReviewController.requestReview()
            }
            result(true)
          }
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
