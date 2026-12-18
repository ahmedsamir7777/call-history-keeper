package com.ahmed.call_history_keeper

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingImportResult: MethodChannel.Result? = null

    companion object {
        private const val REQ_PERMISSIONS = 4201
        private const val REQ_EXPORT = 4202
        private const val REQ_IMPORT = 4203
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        SyncEngine.schedulePeriodic(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "com.ahmed.call_history_keeper/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getState" -> result.success(stateMap())
                    "requestPermissions" -> requestPermissions(result)
                    "syncNow" -> Thread {
                        val added = SyncEngine.sync(this)
                        runOnUiThread {
                            if (added < 0) {
                                result.error("no_permission", "إذن سجل المكالمات مش مفعّل", null)
                            } else {
                                result.success(
                                    mapOf(
                                        "added" to added,
                                        "lastSyncMillis" to SyncEngine.lastSyncMillis(this),
                                        "total" to CallDb.get(this).totalCount(),
                                    )
                                )
                            }
                        }
                    }.start()
                    "getCalls" -> Thread {
                        val calls = CallDb.get(this).allCalls().map { it.toMap() }
                        runOnUiThread { result.success(calls) }
                    }.start()
                    "deleteCall" -> {
                        val id = (call.argument<Number>("id"))?.toLong() ?: 0L
                        result.success(CallDb.get(this).deleteById(id))
                    }
                    "exportCalls" -> startExport(result)
                    "importCalls" -> startImport(result)
                    "setPin" -> result.success(
                        PinLock.set(this, call.argument<String>("pin").orEmpty())
                    )
                    "verifyPin" -> result.success(
                        PinLock.verify(this, call.argument<String>("pin").orEmpty())
                    )
                    "disablePin" -> result.success(
                        PinLock.disable(this, call.argument<String>("pin").orEmpty())
                    )
                    "openAppSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName")
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    "requestBatteryExemption" -> result.success(requestBatteryExemption())
                    "dial" -> {
                        val number = call.argument<String>("number").orEmpty()
                        try {
                            startActivity(
                                Intent(Intent.ACTION_DIAL, Uri.parse("tel:$number"))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Self-update from GitHub Releases (same pattern as Ahmed's other apps).
        MethodChannel(messenger, "com.ahmed.call_history_keeper/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "cacheDir" -> result.success(cacheDir.absolutePath)
                    "canInstall" -> result.success(packageManager.canRequestPackageInstalls())
                    "openInstallSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")!!
                        val uri = FileProvider.getUriForFile(
                            this, "$packageName.fileprovider", File(path)
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_ACTIVITY_NEW_TASK
                            )
                        }
                        startActivity(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun stateMap(): Map<String, Any> {
        val db = CallDb.get(this)
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        return mapOf(
            "hasCallLogPermission" to SyncEngine.hasCallLogPermission(this),
            "hasPhoneStatePermission" to SyncEngine.hasPhoneStatePermission(this),
            "batteryUnrestricted" to pm.isIgnoringBatteryOptimizations(packageName),
            "lockEnabled" to PinLock.enabled(this),
            "lastSyncMillis" to SyncEngine.lastSyncMillis(this),
            "total" to db.totalCount(),
            "outgoingCount" to db.countByType(2),
        )
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        val wanted = arrayOf(
            Manifest.permission.READ_CALL_LOG,
            Manifest.permission.READ_PHONE_STATE,
        ).filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (wanted.isEmpty()) {
            result.success(stateMap())
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(this, wanted.toTypedArray(), REQ_PERMISSIONS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMISSIONS) {
            val result = pendingPermissionResult
            pendingPermissionResult = null
            if (SyncEngine.hasCallLogPermission(this)) {
                // Initial import of everything currently in the system log.
                Thread {
                    SyncEngine.sync(this)
                    SyncEngine.schedulePeriodic(this)
                    runOnUiThread { result?.success(stateMap()) }
                }.start()
            } else {
                result?.success(stateMap())
            }
        }
    }

    private fun requestBatteryExemption(): Boolean {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                startActivity(
                    Intent(
                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:$packageName")
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            }
            true
        } catch (e: Exception) {
            try {
                startActivity(
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                true
            } catch (e2: Exception) {
                false
            }
        }
    }

    // ---- Export / import: manual only, via Storage Access Framework.
    // Ahmed picks the file/place himself; nothing is uploaded anywhere. ----

    private fun startExport(result: MethodChannel.Result) {
        pendingExportResult = result
        val stamp = SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date())
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, "call-history-$stamp.json")
        }
        try {
            startActivityForResult(intent, REQ_EXPORT)
        } catch (e: Exception) {
            pendingExportResult = null
            result.error("export_failed", "مش قادر أفتح شاشة اختيار مكان الحفظ", null)
        }
    }

    private fun startImport(result: MethodChannel.Result) {
        pendingImportResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
        }
        try {
            startActivityForResult(intent, REQ_IMPORT)
        } catch (e: Exception) {
            pendingImportResult = null
            result.error("import_failed", "مش قادر أفتح شاشة اختيار الملف", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_EXPORT -> {
                val result = pendingExportResult; pendingExportResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result?.success(mapOf("cancelled" to true))
                    return
                }
                Thread {
                    try {
                        val calls = CallDb.get(this).allCalls()
                        val array = JSONArray()
                        for (c in calls) {
                            array.put(
                                JSONObject()
                                    .put("number", c.number)
                                    .put("name", c.name)
                                    .put("type", c.type)
                                    .put("dateMillis", c.dateMillis)
                                    .put("durationSec", c.durationSec)
                                    .put("simLabel", c.simLabel)
                            )
                        }
                        val root = JSONObject()
                            .put("app", "call_history_keeper")
                            .put("version", 1)
                            .put("exportedAtMillis", System.currentTimeMillis())
                            .put("calls", array)
                        contentResolver.openOutputStream(uri, "wt")?.use { out ->
                            out.write(root.toString(2).toByteArray(Charsets.UTF_8))
                        } ?: throw IllegalStateException("no output stream")
                        runOnUiThread {
                            result?.success(mapOf("cancelled" to false, "count" to calls.size))
                        }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result?.error("export_failed", "التصدير فشل: ${e.message}", null)
                        }
                    }
                }.start()
            }
            REQ_IMPORT -> {
                val result = pendingImportResult; pendingImportResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result?.success(mapOf("cancelled" to true))
                    return
                }
                Thread {
                    try {
                        val text = contentResolver.openInputStream(uri)?.use { input ->
                            input.readBytes().toString(Charsets.UTF_8)
                        } ?: throw IllegalStateException("no input stream")
                        val array = JSONObject(text).optJSONArray("calls")
                            ?: throw IllegalArgumentException("الملف مش ملف سجل مكالمات")
                        val records = ArrayList<CallRecord>()
                        for (i in 0 until array.length()) {
                            val o = array.optJSONObject(i) ?: continue
                            val number = o.optString("number").trim()
                            if (number.isEmpty()) continue
                            records.add(
                                CallRecord(
                                    number = number,
                                    name = o.optString("name").trim(),
                                    type = o.optInt("type", 0),
                                    dateMillis = o.optLong("dateMillis", 0),
                                    durationSec = o.optLong("durationSec", 0),
                                    simLabel = o.optString("simLabel").trim(),
                                )
                            )
                        }
                        val added = CallDb.get(this).insertAll(records)
                        runOnUiThread {
                            result?.success(
                                mapOf(
                                    "cancelled" to false,
                                    "added" to added,
                                    "skipped" to (records.size - added),
                                )
                            )
                        }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result?.error("import_failed", "الاستيراد فشل: ${e.message}", null)
                        }
                    }
                }.start()
            }
        }
    }
}
