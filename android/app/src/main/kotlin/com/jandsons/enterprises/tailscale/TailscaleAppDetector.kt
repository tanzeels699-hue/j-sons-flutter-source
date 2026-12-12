package com.jandsons.enterprises.tailscale

import android.content.Context
import android.content.pm.PackageManager

object TailscaleAppDetector {

    private const val TAILSCALE_PACKAGE = "com.tailscale.ipn"

    fun isInstalled(context: Context): Boolean {
        return try {
            context.packageManager.getPackageInfo(TAILSCALE_PACKAGE, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }
}
