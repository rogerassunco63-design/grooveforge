package com.grooveforge.grooveforge

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.nio.charset.Charset
import java.util.zip.ZipInputStream

/**
 * Brings SFZ instruments into the app: a folder, or a .zip, chosen in
 * Android's document picker.
 *
 * An SFZ instrument is a text file and a tree of recordings that it names by
 * path. The engine opens them as plain files, many times a second while notes
 * sound, which the picker's content uris do not allow: hence a copy in the
 * app's storage. It is streamed straight there, as a copy in the cache first
 * (what file_picker does) would need twice the room.
 */
class SfzImportPlugin(
    private val activity: Activity,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "com.grooveforge/sfz_import"
        private const val TAG = "GrooveForgeSfz"
        private const val REQUEST_FOLDER = 0x6F11
        private const val REQUEST_ZIP = 0x6F12

        /** Copied between two progress reports. */
        private const val PROGRESS_STEP = 8L shl 20

        /** What a package may hold that no SFZ file can use. */
        private val SKIPPED = setOf(
            "pdf", "nki", "nkc", "nkm", "nkx", "nkr", "exs", "sf2", "zip", "7z",
            "rar", "mp4", "mov", "exe", "dll", "dmg", "pkg", "ds_store",
        )
    }

    /** Why an import failed, as a code Dart turns into words. */
    private class ImportException(val code: String) : Exception(code)

    private val mainHandler = Handler(Looper.getMainLooper())

    /** The call waiting for the picker or the copy, if any. */
    private var pending: MethodChannel.Result? = null

    /** Folder the packages go in, given by Dart. */
    private var library = File("")

    private var copied = 0L
    private var reported = 0L

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val intent = when (call.method) {
            "pickFolder" -> Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
            "pickZip" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                // Browsers save a .zip under several types: offer everything.
                type = "*/*"
            }
            else -> return result.notImplemented()
        }
        if (pending != null) {
            result.error("ALREADY_ACTIVE", "an import is already going on", null)
            return
        }
        pending = result
        library = File(call.argument<String>("library")!!)
        activity.startActivityForResult(
            intent,
            if (call.method == "pickFolder") REQUEST_FOLDER else REQUEST_ZIP,
        )
    }

    /** Handles the picker's answer. Returns whether the request was ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_FOLDER && requestCode != REQUEST_ZIP) return false
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            finish { it.success(null) }
            return true
        }
        Thread { bringIn(uri, isFolder = requestCode == REQUEST_FOLDER) }.start()
        return true
    }

    /** Answers the waiting call, on the main thread. */
    private fun finish(answer: (MethodChannel.Result) -> Unit) {
        mainHandler.post {
            val result = pending
            pending = null
            if (result != null) answer(result)
        }
    }

    /** Copies what was chosen, and answers with the package's folder. */
    private fun bringIn(uri: Uri, isFolder: Boolean) {
        copied = 0
        reported = 0
        // Copied under a name the app ignores, so that one cut short by a
        // closed app never shows up as an instrument.
        val partial = File(library, ".partial")
        try {
            partial.deleteRecursively()
            if (!partial.mkdirs()) throw ImportException("IO_FAILED")
            val name = if (isFolder) copyFolder(uri, partial) else unzip(uri, partial)
            if (partial.walk().none { it.extension.equals("sfz", ignoreCase = true) }) {
                throw ImportException("NO_SFZ")
            }
            val target = freeName(name)
            if (!partial.renameTo(target)) throw ImportException("IO_FAILED")
            finish { it.success(target.absolutePath) }
        } catch (e: Exception) {
            Log.e(TAG, "import failed", e)
            partial.deleteRecursively()
            val full = library.usableSpace < PROGRESS_STEP * 4
            val code = (e as? ImportException)?.code
                ?: if (full) "NO_SPACE" else "IO_FAILED"
            finish { it.error(code, e.message, null) }
        }
    }

    /** [name] in the library, numbered if it is taken. */
    private fun freeName(name: String): File {
        val clean = name.replace(Regex("[/\\\\:]"), "_").trim('.', ' ').ifEmpty { "SFZ" }
        return generateSequence(1) { it + 1 }
            .map { File(library, if (it == 1) clean else "$clean ($it)") }
            .first { !it.exists() }
    }

    // ── From a folder ────────────────────────────────────────────────────────

    /** One entry of a folder chosen in the picker. */
    private class Entry(val id: String, val name: String, val isFolder: Boolean)

    /** Copies the folder [tree] into [target]; returns the folder's name. */
    private fun copyFolder(tree: Uri, target: File): String {
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        copyChildren(tree, rootId, target)
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)
        return displayName(root)
    }

    private fun copyChildren(tree: Uri, folderId: String, target: File) {
        for (entry in childrenOf(tree, folderId)) {
            val file = inside(target, entry.name)
            if (entry.isFolder) {
                file.mkdirs()
                copyChildren(tree, entry.id, file)
            } else if (isWanted(entry.name)) {
                val uri = DocumentsContract.buildDocumentUriUsingTree(tree, entry.id)
                open(uri).use { copy(it, file) }
            }
        }
    }

    private fun childrenOf(tree: Uri, folderId: String): List<Entry> {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, folderId)
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
        )
        val entries = mutableListOf<Entry>()
        activity.contentResolver.query(uri, columns, null, null, null)?.use {
            while (it.moveToNext()) {
                val isFolder = it.getString(2) == Document.MIME_TYPE_DIR
                entries += Entry(it.getString(0), it.getString(1), isFolder)
            }
        }
        return entries
    }

    // ── From a .zip ──────────────────────────────────────────────────────────

    /** Unpacks [uri] into [target]; returns the file's name without ".zip". */
    private fun unzip(uri: Uri, target: File): String {
        try {
            unzip(uri, target, Charsets.UTF_8)
        } catch (e: IllegalArgumentException) {
            // Accented names from an old zipper are not UTF-8.
            target.listFiles()?.forEach { it.deleteRecursively() }
            unzip(uri, target, Charset.forName("windows-1252"))
        }
        return displayName(uri).removeSuffix(".zip").removeSuffix(".ZIP")
    }

    private fun unzip(uri: Uri, target: File, names: Charset) {
        ZipInputStream(open(uri).buffered(), names).use { zip ->
            var entry = zip.nextEntry ?: throw ImportException("NOT_A_ZIP")
            while (true) {
                val name = entry.name.replace('\\', '/')
                val file = inside(target, name)
                if (entry.isDirectory || name.endsWith("/")) {
                    file.mkdirs()
                } else if (isWanted(name)) {
                    file.parentFile?.mkdirs()
                    copy(zip, file)
                }
                entry = zip.nextEntry ?: return
            }
        }
    }

    // ── Both ─────────────────────────────────────────────────────────────────

    /** [name] within [folder]; refuses one that climbs out of it. */
    private fun inside(folder: File, name: String): File {
        val file = File(folder, name)
        if (!file.canonicalPath.startsWith(folder.canonicalPath + File.separator)) {
            throw ImportException("IO_FAILED")
        }
        return file
    }

    /** Whether a file named [name] can be part of an instrument. */
    private fun isWanted(name: String): Boolean {
        // macOS adds a hidden twin to each file it zips.
        if (name.contains("__MACOSX") || name.substringAfterLast('/').startsWith("._")) {
            return false
        }
        return name.substringAfterLast('.', "").lowercase() !in SKIPPED
    }

    private fun open(uri: Uri): InputStream =
        activity.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("no input stream for $uri")

    /** Copies the rest of [input] to [file], reporting progress. */
    private fun copy(input: InputStream, file: File) {
        val buffer = ByteArray(1 shl 18)
        file.outputStream().use { output ->
            while (true) {
                val count = input.read(buffer)
                if (count < 0) return
                output.write(buffer, 0, count)
                copied += count
                report()
            }
        }
    }

    /** Tells Dart how much has been copied, every so often. */
    private fun report() {
        if (copied - reported < PROGRESS_STEP) return
        reported = copied
        val megabytes = (copied shr 20).toInt()
        mainHandler.post { channel.invokeMethod("progress", megabytes) }
    }

    /** The name of a file or folder as the user sees it. */
    private fun displayName(uri: Uri): String {
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME)
        activity.contentResolver.query(uri, columns, null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0)?.let { name -> return name }
        }
        return "SFZ"
    }
}
