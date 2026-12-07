package dev.sagron.zerotrustquests

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * FlutterFragmentActivity, not FlutterActivity: the biometric prompt
 * (local_auth) needs a FragmentActivity.
 */
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Read by lib/privacy/privacy_quest.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zt_quests/privacy")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "read" -> Thread {
                        val values = PrivacySummaryReader.read(applicationContext)
                        runOnUiThread { result.success(values) }
                    }.start()
                    "open" -> result.success(PrivacySummaryReader.open(this))
                    else -> result.notImplemented()
                }
            }
    }
}
