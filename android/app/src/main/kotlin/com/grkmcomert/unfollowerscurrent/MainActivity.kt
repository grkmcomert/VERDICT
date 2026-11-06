package com.grkmcomert.unfollowerscurrent

import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.webkit.CookieManager
import android.webkit.WebStorage
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class MainActivity: FlutterActivity() {

    private val CHANNEL = "com.grkmcomert.unfollowerscurrent/cookie"

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getCookies") {
                val url = call.argument<String>("url")


                val cookieManager = CookieManager.getInstance()
                val cookies = cookieManager.getCookie(url)

                if (cookies != null) {

                    result.success(cookies)
                } else {

                    result.error("NO_COOKIE", "Cookie bulunamadı", null)
                }
            } else if (call.method == "setCookies") {
                // Writes cookies refreshed by the app's own HTTP requests back
                // into the WebView store so both sides keep the same session.
                val url = call.argument<String>("url") ?: "https://www.instagram.com/"
                val cookies = call.argument<Map<String, String>>("cookies") ?: emptyMap()
                val cookieManager = CookieManager.getInstance()
                try {
                    for ((name, value) in cookies) {
                        if (name.isBlank() || value.isBlank()) continue
                        val httpOnly = if (name == "sessionid") "; HttpOnly" else ""
                        cookieManager.setCookie(
                            url,
                            "$name=$value; Domain=.instagram.com; Path=/; Secure; Max-Age=31536000$httpOnly"
                        )
                    }
                    cookieManager.flush()
                    result.success(true)
                } catch (e: Exception) {
                    result.error("SET_COOKIE_FAILED", e.message, null)
                }
            } else if (call.method == "clearCookies") {
                val cookieManager = CookieManager.getInstance()
                try {
                    cookieManager.removeSessionCookies(null)
                    cookieManager.removeAllCookies { removed ->
                        cookieManager.flush()
                        WebStorage.getInstance().deleteAllData()
                        result.success(removed)
                    }
                } catch (e: Exception) {
                    result.error("CLEAR_COOKIE_FAILED", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }

        // Register the native ad factory
        GoogleMobileAdsPlugin.registerNativeAdFactory(
            flutterEngine,
            "adFactoryExample",
            NativeAdFactoryExample(layoutInflater)
        )
    }

    override fun cleanUpFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "adFactoryExample")
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
