package com.huluca.escreenrecorder.overlay

import android.content.Context
import android.graphics.PixelFormat
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager

/**
 * Hears every touch on the screen while a clean recording runs, with NO action from the person: no
 * corner to press, no shaking. It is a 1 x 1 px invisible window that does not take focus or touches
 * ([WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL]) but asks to be told about touches that land
 * OUTSIDE it ([WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH]); Android then calls
 * [MotionEvent.ACTION_OUTSIDE] once for each touch that goes down anywhere else. Nothing is drawn, so
 * nothing reaches the recording, and only the TIME of a touch leaves this class: never its place (even
 * when Android passes one), what was on screen or what was typed. The editor finds the place from the
 * picture.
 */
class TouchWatcher(
    private val ctx: Context,
    /** time of the touch (SystemClock.uptimeMillis). */
    private val onTouch: (uptimeMs: Long) -> Unit,
) {
    private val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private var view: View? = null

    fun show() {
        if (view != null) return
        val v = object : View(ctx) {
            override fun onTouchEvent(e: MotionEvent): Boolean {
                if (e.actionMasked == MotionEvent.ACTION_OUTSIDE) onTouch(e.eventTime)
                return false
            }
        }
        val lp = WindowManager.LayoutParams(
            1, 1,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = 0
            y = 0
        }
        try {
            wm.addView(v, lp)
            view = v
        } catch (e: Exception) {
            android.util.Log.w("TouchWatcher", "cannot add the window", e)
        }
    }

    fun hide() {
        val v = view ?: return
        try { wm.removeView(v) } catch (_: Exception) {}
        view = null
    }
}
