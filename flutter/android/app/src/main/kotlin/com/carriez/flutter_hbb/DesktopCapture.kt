package com.carriez.flutter_hbb

import android.os.Build
import android.os.Handler
import android.os.Looper
import ffi.FFI
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.plugin.common.MethodChannel

class DesktopCapture(private val activity: MainActivity, private val channel: MethodChannel) {
    private val handler = Handler(Looper.getMainLooper())
    private val permission = "android.permission.CAPTURE_KEYBOARD"
    // SDK 36.1 public methods. Keep the upstream compileSdk 36.0 and test the ROM at runtime.
    private val setter = runCatching {
        WindowManager.LayoutParams::class.java.getMethod("setKeyboardCaptureEnabled", Boolean::class.javaPrimitiveType)
    }.getOrNull()
    private val getter = runCatching {
        WindowManager.LayoutParams::class.java.getMethod("hasKeyboardCapture")
    }.getOrNull()
    private var keyboard = false
    private var pointer: View? = null
    private var acquired = false
    private var attempts = 0
    private var notice = ""
    private val pointerPrefs = activity.getSharedPreferences("desktop_pointer", 0)
    private val active get() = pointer != null || keyboard

    init {
        RemotePlaybackService.changed = {
            channel.invokeMethod("audioState", RemotePlaybackService.state(activity))
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "audio", "audioPreference" -> {
                    if (call.method == "audioPreference") {
                        RemotePlaybackService.remember(activity, call.arguments == true)
                    }
                    RemotePlaybackService.set(activity, call.arguments == true)
                    result.success(RemotePlaybackService.state(activity))
                    return@setMethodCallHandler
                }
                "pointerSettings" -> {
                    val speed = call.argument<Number>("speed")?.toFloat() ?: 1f
                    pointerPrefs.edit()
                        .putFloat("speed", speed.coerceIn(0.25f, 5f))
                        .putBoolean("accelerate", call.argument<Boolean>("accelerate") == true)
                        .apply()
                    result.success(null)
                    return@setMethodCallHandler
                }
                "state" -> Unit
                "captureSettings" -> {
                    pointerPrefs.edit()
                        .putBoolean("captureMouse", call.argument<Boolean>("mouse") == true)
                        .putBoolean("captureKeyboard", call.argument<Boolean>("keyboard") == true)
                        .apply()
                    result.success(null)
                    return@setMethodCallHandler
                }
                "release" -> release()
                "mouse" -> mouse(call.arguments == true)
                "keyboard" -> keyboard(call.arguments == true)
                else -> { result.notImplemented(); return@setMethodCallHandler }
            }
            result.success(state())
        }
    }

    private fun state() = mapOf(
        "captureMouse" to pointerPrefs.getBoolean("captureMouse", false),
        "captureKeyboard" to pointerPrefs.getBoolean("captureKeyboard", false),
        "speed" to pointerPrefs.getFloat("speed", 1f).toDouble(),
        "accelerate" to pointerPrefs.getBoolean("accelerate", false),
        "sdk" to Build.VERSION.SDK_INT, "focus" to activity.hasWindowFocus(),
        "api" to (setter != null && getter != null),
        "permission" to (activity.checkCallingOrSelfPermission(permission) == 0),
        "keyboard" to keyboard, "mouse" to acquired,
        "pending" to (pointer != null && !acquired), "notice" to notice,
        "audio" to RemotePlaybackService.state(activity)
    )

    private fun keyboard(enable: Boolean) {
        notice = ""
        if (enable && !activity.hasWindowFocus()) { notice = "視窗未聚焦"; return }
        val set = setter ?: return
        try {
            val attrs = activity.window.attributes
            set.invoke(attrs, enable)
            activity.window.attributes = attrs
            keyboard = getter?.invoke(activity.window.attributes) == true
            if (keyboard != enable) {
                notice = "系統未接受鍵盤設定"
                FFI.logWarning("Keyboard capture change rejected (enable=$enable)")
            }
        } catch (e: Exception) {
            FFI.logWarning("Keyboard capture failed: ${(e.cause ?: e).javaClass.simpleName}")
            notice = "無法變更鍵盤捕獲"
        }
    }

    private val check = object : Runnable {
        override fun run() {
            val view = pointer ?: return
            if (Build.VERSION.SDK_INT < 26) return
            if (view.hasPointerCapture()) {
                if (!acquired) {
                    acquired = true
                    channel.invokeMethod("state", state())
                }
            } else if (acquired || ++attempts >= 10) {
                if (!acquired) FFI.logWarning("Pointer capture timed out")
                release("滑鼠捕獲已取消或未獲系統允許")
                return
            }
            handler.postDelayed(this, 150)
        }
    }

    private fun mouse(enable: Boolean) {
        if (Build.VERSION.SDK_INT < 26) return
        notice = ""
        handler.removeCallbacks(check)
        pointer?.let {
            it.releasePointerCapture()
            it.setOnCapturedPointerListener(null)
        }
        pointer = null
        acquired = false
        attempts = 0
        if (!enable) return
        val view = activity.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)
        if (!activity.hasWindowFocus() || view == null || !view.requestFocus()) {
            FFI.logWarning("Pointer capture failed to focus the remote view")
            notice = "無法聚焦遠端視窗"
            return
        }
        pointer = view
        view.setOnCapturedPointerListener { _, e ->
            var dx = 0f
            var dy = 0f
            if (e.actionMasked == MotionEvent.ACTION_MOVE || e.actionMasked == MotionEvent.ACTION_HOVER_MOVE) {
                val pad = e.isFromSource(android.view.InputDevice.SOURCE_TOUCHPAD)
                val x = if (pad) MotionEvent.AXIS_RELATIVE_X else MotionEvent.AXIS_X
                val y = if (pad) MotionEvent.AXIS_RELATIVE_Y else MotionEvent.AXIS_Y
                dx = e.getAxisValue(x)
                dy = e.getAxisValue(y)
                for (i in 0 until e.historySize) {
                    dx += e.getHistoricalAxisValue(x, i)
                    dy += e.getHistoricalAxisValue(y, i)
                }
            }
            val buttons = if (e.actionMasked == MotionEvent.ACTION_CANCEL) 0 else e.buttonState
            channel.invokeMethod("pointer", listOf(dx, dy, buttons,
                e.getAxisValue(MotionEvent.AXIS_VSCROLL), e.getAxisValue(MotionEvent.AXIS_HSCROLL),
                e.eventTime, e.deviceId))
            true
        }
        view.requestPointerCapture()
        handler.post(check)
    }

    fun focus(focused: Boolean) {
        if (!focused) release()
        channel.invokeMethod("windowFocus", state() + ("focus" to focused))
    }

    fun release(reason: String = "") {
        if (!active) return
        mouse(false)
        if (keyboard) keyboard(false)
        if (notice.isEmpty()) notice = reason
        channel.invokeMethod("released", state())
    }

    fun dispose() {
        RemotePlaybackService.changed = null
        RemotePlaybackService.set(activity, false)
        release()
        channel.setMethodCallHandler(null)
    }
}
