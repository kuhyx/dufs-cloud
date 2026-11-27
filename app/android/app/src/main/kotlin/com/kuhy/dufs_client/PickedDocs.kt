package com.kuhy.dufs_client

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns

// What the upload picker hands back, and the read grants that outlive it.
// A queued upload (Dart: services/upload_queue.dart) keeps only the content
// URI, so it takes the persistable grant here; without it the URI is
// unreadable once the app restarts.
class PickedDocs(private val contentResolver: ContentResolver) {
    // Name and size straight from the document provider; no bytes move.
    fun describe(uri: Uri): Map<String, Any> {
        var name = uri.lastPathSegment ?: "file"
        var size = 0L
        val projection = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                cursor.getString(0)?.let { name = it }
                if (!cursor.isNull(1)) size = cursor.getLong(1)
            }
        }
        // Providers may report a stale 0 (MediaStore for a file still being
        // written); the descriptor's stat is what the bytes will actually be.
        if (size <= 0) {
            try {
                contentResolver.openFileDescriptor(uri, "r")?.use { size = it.statSize }
            } catch (e: Exception) {
                size = 0
            }
        }
        return mapOf("uri" to uri.toString(), "name" to name, "size" to size)
    }

    // False when the provider offers no persistable grant: the upload still
    // waits, but only until the app process ends.
    fun keep(uri: Uri): Boolean = try {
        contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        true
    } catch (e: SecurityException) {
        false
    }

    fun release(uri: Uri): Boolean = try {
        contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        true
    } catch (e: SecurityException) {
        false
    }
}
