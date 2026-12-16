package com.adas.longshot_pro

import android.app.Activity
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import com.adas.longshot_pro.bridge.NativeBridge
import com.adas.longshot_pro.capture.ManualCaptureService

class MainActivity : FlutterActivity() {
    private lateinit var bridge: NativeBridge

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        bridge = NativeBridge(this) { filesDir }
        bridge.configure(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == ManualCaptureService.REQ_CODE) {
            if (resultCode == Activity.RESULT_OK && data != null) {
                val i = Intent(this, ManualCaptureService::class.java).apply {
                    action = ManualCaptureService.ACTION_START
                    putExtra(ManualCaptureService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(ManualCaptureService.EXTRA_RESULT_DATA, data)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
            }
        }
    }
}
