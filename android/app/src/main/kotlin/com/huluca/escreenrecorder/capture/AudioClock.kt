package com.huluca.escreenrecorder.capture

/**
 * Time stamps for the recorded audio chunks.
 *
 * Counting samples alone drifts from the video clock on long recordings (the microphone's real rate
 * is never exactly 48 kHz), so after a while the sound runs ahead of or behind the picture. Each chunk
 * is still stamped by the sample count, but that count is checked against the wall clock the video
 * uses: when the two part by more than [maxDriftUs] the count is moved (a tiny gap) or the chunk is
 * dropped (a tiny skip), so the tracks never part by more than that.
 *
 * The fixed delay between sound and its read (buffering) is measured on the first chunk and kept.
 */
class AudioClock(private val sampleRate: Int, private val chunkFrames: Int, private val maxDriftUs: Long = 60_000) {
    private val chunkUs = chunkFrames * 1_000_000L / sampleRate
    private var originUs = -1L
    private var framesWritten = 0L
    private var biasUs = 0L

    /** Stamp of the next chunk if it ends now. */
    private fun countedUs() = originUs + framesWritten * 1_000_000L / sampleRate

    /**
     * The stamp for a chunk whose read finished at [wallUs] (recording time, pauses taken out), or
     * null when the chunk must be dropped because the sound is running ahead.
     */
    fun next(wallUs: Long): Long? {
        val startUs = wallUs - chunkUs
        if (originUs < 0) {
            originUs = maxOf(0L, startUs)
            biasUs = originUs - startUs
        }
        val drift = countedUs() - (startUs + biasUs)
        if (drift > maxDriftUs) return null
        if (drift < -maxDriftUs) framesWritten += (-drift) * sampleRate / 1_000_000L
        val pts = countedUs()
        framesWritten += chunkFrames
        return pts
    }

    /** Stamp for the end-of-stream buffer. */
    fun endUs(): Long = if (originUs < 0) 0L else countedUs()
}
