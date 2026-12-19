package com.ahmed.call_history_keeper

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyManager

/** Fires on phone-state changes. When a call ends (IDLE) we wait ~2 seconds
 *  for the system to write the call-log row, then copy it into our database —
 *  so the call is saved before it can be deleted from the system log.
 *  Follow-up syncs at +15s and +60s catch rows Samsung writes late. */
class PhoneStateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        if (state != TelephonyManager.EXTRA_STATE_IDLE) return
        SyncEngine.schedulePostCallFollowUps(context)
        val pending = goAsync()
        val appContext = context.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({
            Thread {
                try {
                    SyncEngine.sync(appContext)
                } catch (e: Exception) {
                    // Next sync (alarm / app open) will catch up.
                } finally {
                    pending.finish()
                }
            }.start()
        }, 2000)
    }
}

/** Periodic safety-net sync (every ~6 hours, inexact). */
class SyncAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        val appContext = context.applicationContext
        Thread {
            try {
                SyncEngine.sync(appContext)
            } catch (e: Exception) {
                // Ignore: next run catches up.
            } finally {
                pending.finish()
            }
        }.start()
    }
}

/** After reboot or app update: reschedule the periodic sync and catch up. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        SyncEngine.schedulePeriodic(context)
        val pending = goAsync()
        val appContext = context.applicationContext
        Thread {
            try {
                SyncEngine.sync(appContext)
            } catch (e: Exception) {
                // Ignore: next run catches up.
            } finally {
                pending.finish()
            }
        }.start()
    }
}
