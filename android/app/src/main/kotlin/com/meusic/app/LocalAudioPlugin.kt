package com.meusic.app

import android.content.ContentResolver
import android.content.ContentUris
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.os.Build
import android.provider.MediaStore.Audio.Media
import android.util.Size
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import java.io.IOException

class LocalAudioPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null
    private var networkChannel: EventChannel? = null
    private var networkMonitor: MobileNetworkMonitor? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val resolver = binding.applicationContext.contentResolver
        val messenger = binding.binaryMessenger
        networkMonitor = MobileNetworkMonitor(
            binding.applicationContext.getSystemService(ConnectivityManager::class.java)
        )
        networkChannel = EventChannel(messenger, "com.meusic.app/mobile_network").also {
            it.setStreamHandler(networkMonitor)
        }
        // Flutter dispatches this channel on a serial background task queue.
        channel = MethodChannel(
            messenger, "com.meusic.app/local_audio",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "scanAudio" -> result.success(scanAudio(resolver))
                        "getAlbumArtBytes" -> {
                            val trackUri = mediaUri(call.argument<String>("contentUri"))
                            val albumArtUri = mediaUri(call.argument<String>("albumArtUri"))
                            if (trackUri == null && albumArtUri == null) {
                                result.error("invalid_arguments", "A MediaStore content URI is required.", null)
                            } else {
                                result.success(albumArtBytes(resolver, trackUri, albumArtUri))
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: SecurityException) {
                    result.error("permission_denied", "Media access is not granted.", null)
                } catch (_: Exception) {
                    result.error("media_store_error", "Could not read MediaStore.", null)
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        networkMonitor?.onCancel(null)
        networkMonitor = null
        networkChannel?.setStreamHandler(null)
        networkChannel = null
    }

    private fun scanAudio(resolver: ContentResolver): List<Map<String, Any?>> {
        val collection = Media.EXTERNAL_CONTENT_URI
        val columns = arrayOf(
            Media._ID, Media.TITLE, Media.ARTIST, Media.ALBUM, Media.ALBUM_ID,
            Media.DURATION, Media.DATE_ADDED, Media.MIME_TYPE
        )
        return buildList {
            resolver.query(
                collection, columns,
                "${Media.IS_MUSIC} != 0 AND ${Media.DURATION} >= ?", arrayOf("15000"),
                "${Media.TITLE} COLLATE NOCASE ASC, ${Media._ID} ASC"
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(0)
                    val albumId = if (cursor.isNull(4)) null else cursor.getLong(4)
                    val albumUri = albumId?.takeIf { it > 0 }?.let {
                        ContentUris.withAppendedId(albumArtCollection, it).toString()
                    }
                    add(mapOf(
                        "id" to id,
                        "contentUri" to ContentUris.withAppendedId(collection, id).toString(),
                        "title" to cursor.getString(1),
                        "artist" to cursor.getString(2),
                        "album" to cursor.getString(3),
                        "albumId" to albumId,
                        "durationMs" to cursor.getLong(5),
                        "dateAdded" to cursor.getLong(6), // MediaStore epoch seconds
                        "mimeType" to cursor.getString(7),
                        "albumArtUri" to albumUri
                    ))
                }
            }
        }
    }

    private fun albumArtBytes(
        resolver: ContentResolver, trackUri: Uri?, albumArtUri: Uri?
    ): ByteArray? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            for (uri in listOfNotNull(trackUri, albumArtUri)) {
                try {
                    val thumbnail = resolver.loadThumbnail(uri, Size(512, 512), null)
                    try {
                        val output = ByteArrayOutputStream()
                        if (thumbnail.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                            return output.toByteArray()
                        }
                    } finally {
                        thumbnail.recycle()
                    }
                } catch (_: IOException) {
                    // No thumbnail exposed for this row. Try embedded artwork below.
                } catch (_: IllegalArgumentException) {
                    // Older MediaStore album-art URIs may not support loadThumbnail.
                }
            }
        }

        if (trackUri != null) {
            val retriever = MediaMetadataRetriever()
            try {
                resolver.openFileDescriptor(trackUri, "r")?.use {
                    retriever.setDataSource(it.fileDescriptor)
                    retriever.embeddedPicture?.let { bytes -> return bytes }
                }
            } catch (_: FileNotFoundException) {
                // The media item may have been deleted since the scan.
            } catch (_: IllegalArgumentException) {
                // The file has no readable metadata.
            } catch (error: SecurityException) {
                throw error
            } catch (_: RuntimeException) {
                // Some codecs report unsupported metadata as a RuntimeException.
            } finally {
                retriever.release()
            }
        }

        return albumArtUri?.let {
            try {
                resolver.openInputStream(it)?.use { input -> input.readBytes() }
            } catch (_: FileNotFoundException) {
                null
            }
        }
    }

    private fun mediaUri(value: String?): Uri? = value?.let(Uri::parse)?.takeIf {
        it.scheme == ContentResolver.SCHEME_CONTENT && it.authority == "media"
    }

    private companion object {
        val albumArtCollection: Uri = Uri.parse("content://media/external/audio/albumart")
    }
}

private class MobileNetworkMonitor(private val connectivity: ConnectivityManager?) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private var current: ConnectivityManager.NetworkCallback? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        val manager = connectivity ?: run {
            events.success(false)
            return
        }
        fun isMobile(capabilities: NetworkCapabilities?): Boolean =
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true &&
                !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                main.post {
                    if (current === this) events.success(isMobile(capabilities))
                }
            }

            override fun onLost(network: Network) {
                main.post {
                    if (current === this) events.success(isMobile(manager.getNetworkCapabilities(manager.activeNetwork)))
                }
            }
        }
        try {
            manager.registerDefaultNetworkCallback(callback)
            current = callback
            events.success(isMobile(manager.getNetworkCapabilities(manager.activeNetwork)))
        } catch (_: SecurityException) {
            events.success(false)
        }
    }

    override fun onCancel(arguments: Any?) {
        current?.let { connectivity?.unregisterNetworkCallback(it) }
        current = null
    }
}
