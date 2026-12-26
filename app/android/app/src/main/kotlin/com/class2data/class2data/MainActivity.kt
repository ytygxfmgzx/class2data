package com.class2data.class2data

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.class2data.class2data/backup_storage"
    private val PHOTO_GALLERY_CHANNEL = "com.class2data.class2data/photo_gallery"
    private val REQUEST_CODE_WRITE_GALLERY = 1001

    private var pendingGallerySave: Triple<String, String, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val fileName = call.argument<String>("fileName")!!
                        val sourcePath = call.argument<String>("sourceFilePath")!!
                        saveToDownloads(fileName, sourcePath, result)
                    }
                    "getBackupDirPath" -> {
                        getBackupDirPath(result)
                    }
                    "getLatestBackupInfo" -> {
                        getLatestBackupInfo(result)
                    }
                    "openInFileManager" -> {
                        val dirPath = call.argument<String>("dirPath")!!
                        openInFileManager(dirPath, result)
                    }
                    "getAndroidId" -> {
                        result.success(Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PHOTO_GALLERY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImageToGallery" -> {
                        val sourcePath = call.argument<String>("sourceFilePath")
                        val fileName = call.argument<String>("fileName")
                        if (sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "缺少图片路径或文件名", null)
                            return@setMethodCallHandler
                        }
                        handleSaveImageToGallery(sourcePath, fileName, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_WRITE_GALLERY) {
            val pending = pendingGallerySave
            pendingGallerySave = null
            if (pending != null) {
                val (sourcePath, fileName, result) = pending
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    copyImageToGalleryAsync(sourcePath, fileName, result)
                } else {
                    result.error("PERMISSION_DENIED", "未获得相册写入权限，请在系统设置中开启", null)
                }
            }
        }
    }

    private fun handleSaveImageToGallery(
        sourcePath: String,
        fileName: String,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                pendingGallerySave = Triple(sourcePath, fileName, result)
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                    REQUEST_CODE_WRITE_GALLERY,
                )
                return
            }
        }
        copyImageToGalleryAsync(sourcePath, fileName, result)
    }

    private fun copyImageToGalleryAsync(
        sourcePath: String,
        fileName: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            try {
                val sourceFile = File(sourcePath)
                if (!sourceFile.exists() || !sourceFile.isFile) {
                    runOnUiThread {
                        result.error("FILE_NOT_FOUND", "照片文件不存在，无法保存", null)
                    }
                    return@Thread
                }

                val mimeType = getImageMimeType(fileName)

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                        put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                        put(
                            MediaStore.Images.Media.RELATIVE_PATH,
                            "${Environment.DIRECTORY_PICTURES}/课小记",
                        )
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        values,
                    )
                    if (uri == null) {
                        runOnUiThread {
                            result.error("SAVE_FAILED", "无法创建系统相册文件", null)
                        }
                        return@Thread
                    }
                    try {
                        val outputStream = contentResolver.openOutputStream(uri)
                            ?: throw IllegalStateException("无法打开相册输出流")
                        outputStream.use { out ->
                            sourceFile.inputStream().use { input ->
                                input.copyTo(out)
                            }
                        }
                        val completeValues = ContentValues().apply {
                            put(MediaStore.Images.Media.IS_PENDING, 0)
                        }
                        contentResolver.update(uri, completeValues, null, null)
                    } catch (e: Exception) {
                        try {
                            contentResolver.delete(uri, null, null)
                        } catch (_: Exception) {}
                        throw e
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val picturesDir = Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_PICTURES,
                    )
                    val albumDir = File(picturesDir, "课小记")
                    if (!albumDir.exists()) albumDir.mkdirs()

                    var target = File(albumDir, fileName)
                    if (target.exists()) {
                        val baseName = fileName.substringBeforeLast('.', fileName)
                        val ext = fileName.substringAfterLast('.', "")
                        var index = 1
                        while (target.exists()) {
                            val candidate = if (ext.isEmpty()) {
                                "${baseName}_$index"
                            } else {
                                "${baseName}_$index.$ext"
                            }
                            target = File(albumDir, candidate)
                            index++
                        }
                    }

                    sourceFile.copyTo(target, overwrite = false)
                    MediaScannerConnection.scanFile(
                        applicationContext,
                        arrayOf(target.absolutePath),
                        arrayOf(mimeType),
                        null,
                    )
                }

                runOnUiThread { result.success(null) }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error("SAVE_FAILED", e.message ?: "保存到相册失败", null)
                }
            }
        }.start()
    }

    private fun getImageMimeType(fileName: String): String {
        return when (fileName.substringAfterLast('.', "").lowercase()) {
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "heic", "heif" -> "image/heic"
            "jpg", "jpeg" -> "image/jpeg"
            else -> getMimeType(fileName).takeIf { it.startsWith("image/") } ?: "image/jpeg"
        }
    }

    private fun getBackupDirPath(result: MethodChannel.Result) {
        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            "kexiaoji/backup",
        )
        result.success(dir.absolutePath)
    }

    private fun getLatestBackupInfo(result: MethodChannel.Result) {
        try {
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/kexiaoji/backup"

            var selection = "${MediaStore.Downloads.RELATIVE_PATH} = ? AND ${MediaStore.Downloads.MIME_TYPE} = ?"
            val selectionArgs = mutableListOf("$relativePath/", "application/zip")

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                selection += " AND ${MediaStore.Downloads.IS_TRASHED} = 0"
            }

            val sortOrder = "${MediaStore.Downloads.DATE_MODIFIED} DESC"

            val cursor = contentResolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                arrayOf(
                    MediaStore.Downloads._ID,
                    MediaStore.Downloads.DISPLAY_NAME,
                    MediaStore.Downloads.SIZE,
                    MediaStore.Downloads.DATE_MODIFIED,
                    MediaStore.Downloads.DATA,
                ),
                selection,
                selectionArgs.toTypedArray(),
                sortOrder,
            )

            if (cursor == null) {
                result.success(null)
                return
            }

            cursor.use {
                while (it.moveToNext()) {
                    val id = it.getLong(it.getColumnIndexOrThrow(MediaStore.Downloads._ID))
                    val name = it.getString(it.getColumnIndexOrThrow(MediaStore.Downloads.DISPLAY_NAME))
                    val size = it.getLong(it.getColumnIndexOrThrow(MediaStore.Downloads.SIZE))
                    val dateModified = it.getLong(it.getColumnIndexOrThrow(MediaStore.Downloads.DATE_MODIFIED))
                    val dataPath = it.getString(it.getColumnIndexOrThrow(MediaStore.Downloads.DATA))

                    // 通过 ContentResolver 验证文件真正可读（排除已删除/回收站幽灵记录）
                    val contentUri = ContentUris.withAppendedId(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI, id,
                    )
                    try {
                        contentResolver.openInputStream(contentUri)?.close()
                    } catch (_: Exception) {
                        continue
                    }

                    val info = hashMapOf<String, Any>(
                        "name" to name,
                        "size" to size,
                        "lastModified" to dateModified * 1000L,
                        "path" to dataPath,
                    )
                    result.success(info)
                    return
                }
            }
            result.success(null)
        } catch (e: Exception) {
            result.success(null)
        }
    }

    private fun saveToDownloads(
        fileName: String,
        sourcePath: String,
        result: MethodChannel.Result,
    ) {
        try {
            val sourceFile = File(sourcePath)
            if (!sourceFile.exists()) {
                result.error("FILE_NOT_FOUND", "源文件不存在: $sourcePath", null)
                return
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                    put(MediaStore.Downloads.MIME_TYPE, getMimeType(fileName))
                    put(
                        MediaStore.Downloads.RELATIVE_PATH,
                        "${Environment.DIRECTORY_DOWNLOADS}/kexiaoji/backup",
                    )
                }
                val uri = contentResolver.insert(
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                    values,
                )
                if (uri == null) {
                    result.error("INSERT_FAILED", "无法创建文件", null)
                    return
                }
                contentResolver.openOutputStream(uri)?.use { out ->
                    sourceFile.inputStream().use { it.copyTo(out) }
                }
                sourceFile.delete()
                val dir = File(
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                    "kexiaoji/backup",
                )
                result.success(File(dir, fileName).absolutePath)
            } else {
                val dir = File(
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                    "kexiaoji/backup",
                )
                if (!dir.exists()) dir.mkdirs()
                val target = File(dir, fileName)
                sourceFile.copyTo(target, overwrite = true)
                sourceFile.delete()
                result.success(target.absolutePath)
            }
        } catch (e: Exception) {
            result.error("SAVE_FAILED", e.message, null)
        }
    }

    private fun openInFileManager(
        dirPath: String,
        result: MethodChannel.Result,
    ) {
        try {
            val dir = File(dirPath)
            if (!dir.exists()) dir.mkdirs()

            // 方案1：DocumentsUI + vnd.android.document/directory
            try {
                val docUri = Uri.parse(
                    "content://com.android.externalstorage.documents/document/primary%3ADownload%2Fkexiaoji%2Fbackup"
                )
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(docUri, "vnd.android.document/directory")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                if (intent.resolveActivity(packageManager) != null) {
                    startActivity(intent)
                    result.success(true)
                    return
                }
            } catch (_: Exception) {}

            // 方案2：FileProvider + resource/folder（部分文件管理器支持）
            try {
                val uri = FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.fileprovider",
                    dir,
                )
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "resource/folder")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                if (intent.resolveActivity(packageManager) != null) {
                    startActivity(intent)
                    result.success(true)
                    return
                }
            } catch (_: Exception) {}

            // 无法打开目录，返回 false 让 Flutter 侧展示路径提示
            result.success(false)
        } catch (e: Exception) {
            result.error("OPEN_FAILED", e.message, null)
        }
    }

    private fun getMimeType(fileName: String): String {
        val extension = fileName.substringAfterLast('.', "")
        return MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(extension) ?: "application/octet-stream"
    }
}
