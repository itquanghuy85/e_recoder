package com.huluca.escreenrecorder

import android.content.Context
import android.media.projection.MediaProjectionManager
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * Audit 22/12 security #7 (owner's choice 23/12/2026): from Android 14 the consent screen lets the person
 * share one app instead of the whole screen. The app forced the whole screen
 * (createConfigForDefaultDisplay), which took that more private choice away.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CaptureIntentTest {
    @Test fun android14ConsentDoesNotForceTheWholeScreen() {
        val ctx = RuntimeEnvironment.getApplication()
        val mpm = ctx.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val intent = screenCaptureIntent(mpm)
        assertFalse(
            intent.extras?.keySet().orEmpty().any { it.contains("MEDIA_PROJECTION_CONFIG") },
        )
    }
}
