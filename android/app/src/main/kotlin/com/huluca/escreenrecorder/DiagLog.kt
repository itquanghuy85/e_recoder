package com.huluca.escreenrecorder

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * A short diagnostic trail of the save path (service -> bus -> channel -> Flutter -> screen), kept in
 * the app's own files (`files/diag.log`, ~256 KB, older half dropped). Some phones (ColorOS) hide an
 * app's logcat lines, so this file is the one place that always tells what happened after Stop.
 * Read on a debug build with `adb shell run-as com.huluca.escreenrecorder cat files/diag.log`.
 * Holds no user content: event names, counts, content URIs.
 *
 * In a release build (not debuggable) it is quieter: nothing goes to logcat, the touch and locate lines
 * (times and places of the user's touches) are not kept, and content URIs are shortened to their id.
 */
object DiagLog {
    private const val MAX_BYTES = 256 * 1024
    @Volatile private var file: File? = null
    @Volatile internal var release = false
    private val fmt = SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.US)
    private val PRIVATE_TAGS = setOf("touch", "locate")
    private val URI = Regex("content://[^\\s,)]*?(\\d+)(?=[\\s,)]|$)")

    fun init(ctx: Context) {
        release = (ctx.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0
        if (file == null) file = File(ctx.applicationContext.filesDir, "diag.log")
    }

    /** What a release build keeps of a line, or null when it keeps nothing. */
    internal fun redact(tag: String, msg: String): String? {
        if (!release) return msg
        if (tag in PRIVATE_TAGS) return null
        return URI.replace(msg) { "content://…/${it.groupValues[1]}" }
    }

    @Synchronized
    fun log(tag: String, raw: String) {
        val msg = redact(tag, raw) ?: return
        if (!release) {
            try { Log.w("ESR/$tag", msg) } catch (_: RuntimeException) {} // plain JVM tests have no Log
        }
        val f = file ?: return
        try {
            if (f.length() > MAX_BYTES) {
                val keep = f.readText().takeLast(MAX_BYTES / 2)
                f.writeText(keep)
            }
            f.appendText("${fmt.format(Date())} [$tag] $msg\n")
        } catch (_: Exception) {
            // A diagnostic that cannot be written must never break recording.
        }
    }
}
