package com.huluca.escreenrecorder

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * A finished export must not leave the ongoing "Exporting 99%" notification in the shade (seen on
 * ColorOS when the result replaced it in place): the progress one goes, the result has its own id.
 */
@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ExportServiceNotifTest {
    @Test
    fun `finishing removes the progress notification and posts the result separately`() {
        val svc = Robolectric.buildService(ExportService::class.java).create().get()
        val nm = svc.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        // Unit tests run without app resources: build the notifications here, not with getString.
        nm.createNotificationChannel(
            NotificationChannel(ExportService.CHANNEL, "export", NotificationManager.IMPORTANCE_LOW),
        )
        fun n(text: String, ongoing: Boolean) = Notification.Builder(svc, ExportService.CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentText(text)
            .setOngoing(ongoing)
            .build()
        svc.goForeground(n("99%", true))
        assertNotNull(shadowOf(nm).getNotification(ExportService.NOTIF_ID))

        svc.finish(n("done", false))

        assertNull(shadowOf(nm).getNotification(ExportService.NOTIF_ID))
        val done = shadowOf(nm).getNotification(ExportService.RESULT_ID)
        assertNotNull(done)
        assertEquals("done", done.extras.getString("android.text"))
        assertEquals(1, shadowOf(nm).size())
    }

    /** Cancel from the notification: the progress notification goes and the service stops. */
    @Test
    fun `cancel from the notification removes it and stops the service`() {
        val ctl = Robolectric.buildService(ExportService::class.java).create()
        val svc = ctl.get()
        val nm = svc.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.createNotificationChannel(
            NotificationChannel(ExportService.CHANNEL, "export", NotificationManager.IMPORTANCE_LOW),
        )
        svc.goForeground(
            Notification.Builder(svc, ExportService.CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentText("40%")
                .setOngoing(true)
                .build(),
        )
        assertNotNull(shadowOf(nm).getNotification(ExportService.NOTIF_ID))

        svc.onStartCommand(android.content.Intent(ExportService.ACTION_CANCEL), 0, 2)

        assertNull(shadowOf(nm).getNotification(ExportService.NOTIF_ID))
        assertEquals(true, shadowOf(svc).isStoppedBySelf)
    }
}

