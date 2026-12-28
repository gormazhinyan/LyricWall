package app.lyricwall.car

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import java.security.MessageDigest

object Caller {
    fun allowed(list: Array<String>): Map<String, Set<String>> =
        list.map { it.split(',') }.filter { it.size == 2 }.groupBy({ it[1].trim() }, { it[0].replace(":", "").trim().lowercase() }).mapValues { it.value.toSet() }

    fun isTrusted(context: Context, name: String, uid: Int): Boolean {
        if (uid == Process.myUid() || uid == Process.SYSTEM_UID) return true
        val manager = context.packageManager
        if (manager.getPackagesForUid(uid)?.contains(name) != true) return false
        if (manager.checkPermission("android.permission.MEDIA_CONTENT_CONTROL", name) == PackageManager.PERMISSION_GRANTED) return true
        val known = allowed(context.resources.getStringArray(androidx.car.app.R.array.hosts_allowlist_sample))[name] ?: return false
        val own = signers(manager, name)
        return own.isNotEmpty() && own.all { it in known }
    }

    @SuppressLint("PackageManagerGetSignatures")
    @Suppress("DEPRECATION")
    private fun signers(manager: PackageManager, name: String): List<String> = runCatching {
        val list = if (Build.VERSION.SDK_INT >= 28) manager.getPackageInfo(name, PackageManager.GET_SIGNING_CERTIFICATES).signingInfo?.apkContentsSigners
        else manager.getPackageInfo(name, PackageManager.GET_SIGNATURES).signatures
        list.orEmpty().map { s -> MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) } }
    }.getOrDefault(emptyList())
}
