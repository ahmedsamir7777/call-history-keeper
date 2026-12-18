package com.ahmed.call_history_keeper

import android.Manifest
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.SystemClock
import android.provider.CallLog
import androidx.core.content.ContextCompat

object SyncEngine {
    private const val ALARM_REQUEST = 4101
    private const val FOLLOW_UP_15S_REQUEST = 4102
    private const val FOLLOW_UP_60S_REQUEST = 4103
    private const val PERIOD_MS = 6L * 60L * 60L * 1000L // 6 hours

    fun hasCallLogPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(
            context, Manifest.permission.READ_CALL_LOG
        ) == PackageManager.PERMISSION_GRANTED

    fun hasPhoneStatePermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(
            context, Manifest.permission.READ_PHONE_STATE
        ) == PackageManager.PERMISSION_GRANTED

    /**
     * Copy every call currently in the system log into our own database.
     * Existing rows are deduped, so this is safe to run any time and also
     * serves as the initial import on first permission grant.
     * Returns the number of newly added calls, or -1 without permission.
     */
    fun sync(context: Context): Int {
        if (!hasCallLogPermission(context)) return -1
        val records = ArrayList<CallRecord>()
        val projection = arrayOf(
            CallLog.Calls._ID,
            CallLog.Calls.NUMBER,
            CallLog.Calls.CACHED_NAME,
            CallLog.Calls.TYPE,
            CallLog.Calls.DATE,
            CallLog.Calls.DURATION,
            CallLog.Calls.PHONE_ACCOUNT_ID,
        )
        try {
            context.contentResolver.query(
                CallLog.Calls.CONTENT_URI, projection, null, null,
                "${CallLog.Calls.DATE} DESC"
            )?.use { c ->
                val iId = c.getColumnIndex(CallLog.Calls._ID)
                val iNumber = c.getColumnIndex(CallLog.Calls.NUMBER)
                val iName = c.getColumnIndex(CallLog.Calls.CACHED_NAME)
                val iType = c.getColumnIndex(CallLog.Calls.TYPE)
                val iDate = c.getColumnIndex(CallLog.Calls.DATE)
                val iDuration = c.getColumnIndex(CallLog.Calls.DURATION)
                val iSim = c.getColumnIndex(CallLog.Calls.PHONE_ACCOUNT_ID)
                while (c.moveToNext()) {
                    val number = (if (iNumber >= 0) c.getString(iNumber) else null)
                        ?.trim().orEmpty()
                    if (number.isEmpty()) continue
                    records.add(
                        CallRecord(
                            systemId = if (iId >= 0) c.getLong(iId) else 0,
                            number = number,
                            name = (if (iName >= 0) c.getString(iName) else null)
                                ?.trim().orEmpty(),
                            type = if (iType >= 0) c.getInt(iType) else 0,
                            dateMillis = if (iDate >= 0) c.getLong(iDate) else 0,
                            durationSec = if (iDuration >= 0) c.getLong(iDuration) else 0,
                            simLabel = (if (iSim >= 0) c.getString(iSim) else null)
                                ?.trim().orEmpty(),
                        )
                    )
                }
            }
        } catch (e: SecurityException) {
            return -1
        }
        val db = CallDb.get(context)
        val added = db.insertAll(records)
        db.setMeta("last_sync_millis", System.currentTimeMillis().toString())
        return added
    }

    fun lastSyncMillis(context: Context): Long =
        CallDb.get(context).getMeta("last_sync_millis")?.toLongOrNull() ?: 0L

    /** Repeated post-call sync: Samsung sometimes writes the call-log row
     *  late, so after a call ends we sync again at +15s and +60s (on top of
     *  the immediate ~2s sync). One-shot alarms, because a broadcast
     *  receiver cannot stay alive for a minute. Dedupe makes repeats safe. */
    fun schedulePostCallFollowUps(context: Context) {
        try {
            val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val now = SystemClock.elapsedRealtime()
            for ((request, delayMs) in listOf(
                FOLLOW_UP_15S_REQUEST to 15_000L,
                FOLLOW_UP_60S_REQUEST to 60_000L,
            )) {
                val intent = Intent(context, SyncAlarmReceiver::class.java)
                val pending = PendingIntent.getBroadcast(
                    context, request, intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                alarm.setAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    now + delayMs,
                    pending
                )
            }
        } catch (e: Exception) {
            // Immediate sync / app open / periodic alarm still cover us.
        }
    }

    /** Inexact repeating alarm: a safety net in case the phone-state
     *  receiver was missed (e.g. Samsung battery restrictions). */
    fun schedulePeriodic(context: Context) {
        try {
            val alarm = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(context, SyncAlarmReceiver::class.java)
            val pending = PendingIntent.getBroadcast(
                context, ALARM_REQUEST, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            alarm.setInexactRepeating(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + PERIOD_MS,
                PERIOD_MS,
                pending
            )
        } catch (e: Exception) {
            // Sync on app open / call end still covers us.
        }
    }
}
