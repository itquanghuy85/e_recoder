package com.huluca.escreenrecorder

/** Phone makers whose system screens behave differently. */
object DeviceQuirks {
    /** ColorOS opens the list of all apps for "display over other apps", not the app's own page. */
    fun opensAppList(manufacturer: String) =
        manufacturer.lowercase() in setOf("oppo", "realme", "oneplus")
}
