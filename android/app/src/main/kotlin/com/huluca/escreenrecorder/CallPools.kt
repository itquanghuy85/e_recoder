package com.huluca.escreenrecorder

/** Which thread pool a channel call runs on (see MainActivity.async). */
object CallPools {
    /** Calls that can take seconds to minutes; everything else goes on the quick pool. */
    private val LONG = setOf(
        "scanTouches", "locateTouches", "loudness", "processVoice", "waveform", "analyzeIdle", "saveImage",
    )

    fun isLong(name: String) = name in LONG
}
