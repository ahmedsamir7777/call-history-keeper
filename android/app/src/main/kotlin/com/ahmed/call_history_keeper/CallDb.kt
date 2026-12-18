package com.ahmed.call_history_keeper

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

data class CallRecord(
    val id: Long = 0,
    val systemId: Long = 0,
    val number: String,
    val name: String = "",
    val type: Int,
    val dateMillis: Long,
    val durationSec: Long = 0,
    val simLabel: String = "",
) {
    /** Composite identity: system _id can be reused after deletion, so never
     *  dedupe on it alone. */
    val dedupeKey: String get() = "$dateMillis|$number|$type|$durationSec"

    fun toMap(): Map<String, Any> = mapOf(
        "id" to id,
        "systemId" to systemId,
        "number" to number,
        "name" to name,
        "type" to type,
        "dateMillis" to dateMillis,
        "durationSec" to durationSec,
        "simLabel" to simLabel,
    )
}

/** The app's own copy of the call history. Rows are only ever added by sync /
 *  import, and only removed when Ahmed deletes them inside the app.
 *  Deleting a call from the system log never touches this database. */
class CallDb(context: Context) :
    SQLiteOpenHelper(context.applicationContext, "calls.db", null, 1) {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE calls (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                system_id INTEGER NOT NULL DEFAULT 0,
                number TEXT NOT NULL,
                name TEXT NOT NULL DEFAULT '',
                type INTEGER NOT NULL,
                date_millis INTEGER NOT NULL,
                duration_sec INTEGER NOT NULL DEFAULT 0,
                sim_label TEXT NOT NULL DEFAULT '',
                dedupe_key TEXT NOT NULL UNIQUE
            )
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX idx_calls_date ON calls(date_millis DESC)")
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        // Calls Ahmed deleted inside the app: sync/import must never
        // resurrect them just because they still exist in the system log.
        db.execSQL("CREATE TABLE tombstones (dedupe_key TEXT PRIMARY KEY)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        // v1: nothing yet. Never drop the calls table on upgrade.
    }

    /** Returns how many rows were actually added (duplicates are ignored). */
    fun insertAll(records: List<CallRecord>): Int {
        if (records.isEmpty()) return 0
        val db = writableDatabase
        var added = 0
        val tombstoned = HashSet<String>()
        db.query("tombstones", arrayOf("dedupe_key"), null, null, null, null, null)
            .use { c -> while (c.moveToNext()) c.getString(0)?.let { tombstoned.add(it) } }
        db.beginTransaction()
        try {
            for (r in records) {
                if (r.dedupeKey in tombstoned) continue
                val values = ContentValues().apply {
                    put("system_id", r.systemId)
                    put("number", r.number)
                    put("name", r.name)
                    put("type", r.type)
                    put("date_millis", r.dateMillis)
                    put("duration_sec", r.durationSec)
                    put("sim_label", r.simLabel)
                    put("dedupe_key", r.dedupeKey)
                }
                val rowId = db.insertWithOnConflict(
                    "calls", null, values, SQLiteDatabase.CONFLICT_IGNORE
                )
                if (rowId != -1L) added++
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return added
    }

    fun allCalls(limit: Int = 20000): List<CallRecord> {
        val out = ArrayList<CallRecord>()
        readableDatabase.query(
            "calls",
            arrayOf("id", "system_id", "number", "name", "type", "date_millis", "duration_sec", "sim_label"),
            null, null, null, null, "date_millis DESC", limit.toString()
        ).use { c ->
            while (c.moveToNext()) {
                out.add(
                    CallRecord(
                        id = c.getLong(0),
                        systemId = c.getLong(1),
                        number = c.getString(2) ?: "",
                        name = c.getString(3) ?: "",
                        type = c.getInt(4),
                        dateMillis = c.getLong(5),
                        durationSec = c.getLong(6),
                        simLabel = c.getString(7) ?: "",
                    )
                )
            }
        }
        return out
    }

    fun deleteById(id: Long): Boolean {
        val db = writableDatabase
        var key: String? = null
        db.query(
            "calls", arrayOf("dedupe_key"), "id = ?", arrayOf(id.toString()),
            null, null, null
        ).use { c -> if (c.moveToFirst()) key = c.getString(0) }
        val deleted = db.delete("calls", "id = ?", arrayOf(id.toString())) > 0
        if (deleted && key != null) {
            val values = ContentValues().apply { put("dedupe_key", key) }
            db.insertWithOnConflict(
                "tombstones", null, values, SQLiteDatabase.CONFLICT_IGNORE
            )
        }
        return deleted
    }

    fun countByType(type: Int): Int {
        readableDatabase.rawQuery(
            "SELECT COUNT(*) FROM calls WHERE type = ?", arrayOf(type.toString())
        ).use { c -> return if (c.moveToFirst()) c.getInt(0) else 0 }
    }

    fun totalCount(): Int {
        readableDatabase.rawQuery("SELECT COUNT(*) FROM calls", null)
            .use { c -> return if (c.moveToFirst()) c.getInt(0) else 0 }
    }

    fun setMeta(key: String, value: String) {
        val values = ContentValues().apply { put("key", key); put("value", value) }
        writableDatabase.insertWithOnConflict(
            "meta", null, values, SQLiteDatabase.CONFLICT_REPLACE
        )
    }

    fun getMeta(key: String): String? {
        readableDatabase.query(
            "meta", arrayOf("value"), "key = ?", arrayOf(key), null, null, null
        ).use { c -> return if (c.moveToFirst()) c.getString(0) else null }
    }

    companion object {
        @Volatile private var instance: CallDb? = null
        fun get(context: Context): CallDb =
            instance ?: synchronized(this) {
                instance ?: CallDb(context).also { instance = it }
            }
    }
}
