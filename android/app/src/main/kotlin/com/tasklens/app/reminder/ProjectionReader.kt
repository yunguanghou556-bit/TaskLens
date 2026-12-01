package com.tasklens.app.reminder

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import java.io.File

data class ProjectionRecord(
    val platformNotificationId: Int,
    val taskId: String,
    val scheduleRevision: Int,
    val triggerAtUtcMs: Long,
    val active: Boolean,
    val isCompleted: Boolean,
    val titleSnapshot: String,
    val bodySnapshot: String,
    val projectionVersion: Int
)

sealed interface ProjectionReadResult {
    data class Found(val record: ProjectionRecord) : ProjectionReadResult
    data object NotFound : ProjectionReadResult
    data object DatabaseMissing : ProjectionReadResult
    data class Failed(val errorCode: String) : ProjectionReadResult
}

/**
 * 原生提醒投影只读访问器。
 * 架构约束：严禁在此类创建、迁移或写入任何 SQLite 表。
 */
object ProjectionReader {
    const val DB_FILE_NAME = "tasklens.sqlite"
    private const val MAX_RETRIES = 3
    private const val RETRY_DELAY_MS = 60L

    fun getDatabaseFile(context: Context): File {
        val dbFile = context.getDatabasePath(DB_FILE_NAME)
        dbFile.parentFile?.let { parent ->
            if (!parent.exists()) {
                parent.mkdirs()
            }
        }
        return dbFile
    }

    fun getCanonicalPath(context: Context): String {
        return getDatabaseFile(context).canonicalPath
    }

    fun readByNotificationId(context: Context, platformNotificationId: Int): ProjectionReadResult {
        val dbFile = getDatabaseFile(context)
        if (!dbFile.exists()) {
            return ProjectionReadResult.DatabaseMissing
        }

        var lastError = "sqlite_read_failed"
        for (attempt in 1..MAX_RETRIES) {
            var db: SQLiteDatabase? = null
            try {
                db = SQLiteDatabase.openDatabase(
                    dbFile.path,
                    null,
                    SQLiteDatabase.OPEN_READONLY
                )
                db.rawQuery("PRAGMA busy_timeout = 400", null).use { }
                val sql = """
                    SELECT platform_notification_id, task_id, schedule_revision,
                           trigger_at_utc_ms, active, is_completed,
                           title_snapshot, body_snapshot, projection_version
                    FROM native_reminder_projection
                    WHERE platform_notification_id = ?
                    LIMIT 1
                """.trimIndent()
                db.rawQuery(sql, arrayOf(platformNotificationId.toString())).use { cursor ->
                    if (!cursor.moveToFirst()) {
                        return ProjectionReadResult.NotFound
                    }
                    return ProjectionReadResult.Found(
                        ProjectionRecord(
                            platformNotificationId = cursor.getInt(0),
                            taskId = cursor.getString(1),
                            scheduleRevision = cursor.getInt(2),
                            triggerAtUtcMs = cursor.getLong(3),
                            active = cursor.getInt(4) == 1,
                            isCompleted = cursor.getInt(5) == 1,
                            titleSnapshot = cursor.getString(6) ?: "",
                            bodySnapshot = cursor.getString(7) ?: "",
                            projectionVersion = cursor.getInt(8)
                        )
                    )
                }
            } catch (e: SQLiteException) {
                lastError = "sqlite_exception_${e.javaClass.simpleName}"
                if (attempt < MAX_RETRIES) {
                    try {
                        Thread.sleep(RETRY_DELAY_MS)
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        return ProjectionReadResult.Failed("interrupted")
                    }
                }
            } catch (e: Exception) {
                return ProjectionReadResult.Failed("unexpected_${e.javaClass.simpleName}")
            } finally {
                try {
                    db?.close()
                } catch (_: Exception) {
                }
            }
        }
        return ProjectionReadResult.Failed(lastError)
    }

    fun readFutureActiveProjections(
        context: Context,
        nowUtcMs: Long,
        limit: Int = 400
    ): Result<List<ProjectionRecord>> {
        val dbFile = getDatabaseFile(context)
        if (!dbFile.exists()) {
            return Result.success(emptyList())
        }

        var lastException: Exception? = null
        for (attempt in 1..MAX_RETRIES) {
            var db: SQLiteDatabase? = null
            try {
                db = SQLiteDatabase.openDatabase(
                    dbFile.path,
                    null,
                    SQLiteDatabase.OPEN_READONLY
                )
                db.rawQuery("PRAGMA busy_timeout = 400", null).use { }
                val sql = """
                    SELECT platform_notification_id, task_id, schedule_revision,
                           trigger_at_utc_ms, active, is_completed,
                           title_snapshot, body_snapshot, projection_version
                    FROM native_reminder_projection
                    WHERE active = 1
                      AND is_completed = 0
                      AND trigger_at_utc_ms > ?
                    ORDER BY trigger_at_utc_ms ASC
                    LIMIT ?
                """.trimIndent()
                val items = mutableListOf<ProjectionRecord>()
                db.rawQuery(sql, arrayOf(nowUtcMs.toString(), limit.toString())).use { cursor ->
                    while (cursor.moveToNext()) {
                        items.add(
                            ProjectionRecord(
                                platformNotificationId = cursor.getInt(0),
                                taskId = cursor.getString(1),
                                scheduleRevision = cursor.getInt(2),
                                triggerAtUtcMs = cursor.getLong(3),
                                active = cursor.getInt(4) == 1,
                                isCompleted = cursor.getInt(5) == 1,
                                titleSnapshot = cursor.getString(6) ?: "",
                                bodySnapshot = cursor.getString(7) ?: "",
                                projectionVersion = cursor.getInt(8)
                            )
                        )
                    }
                }
                return Result.success(items)
            } catch (e: SQLiteException) {
                lastException = e
                if (attempt < MAX_RETRIES) {
                    try {
                        Thread.sleep(RETRY_DELAY_MS)
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        return Result.failure(e)
                    }
                }
            } catch (e: Exception) {
                return Result.failure(e)
            } finally {
                try {
                    db?.close()
                } catch (_: Exception) {
                }
            }
        }
        return Result.failure(lastException ?: SQLiteException("sqlite_read_failed"))
    }
}
