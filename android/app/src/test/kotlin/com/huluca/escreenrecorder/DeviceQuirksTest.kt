package com.huluca.escreenrecorder

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceQuirksTest {
    @Test fun colorOsPhonesGetTheHint() {
        for (m in listOf("OPPO", "oppo", "realme", "OnePlus")) assertTrue(m, DeviceQuirks.opensAppList(m))
        for (m in listOf("samsung", "Google", "Xiaomi")) assertFalse(m, DeviceQuirks.opensAppList(m))
    }
}
