package app.vezham.ark.data

import android.content.Context
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.documentfile.provider.DocumentFile
import app.vezham.ark.BuildConfig
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.IOException
import java.net.URI
import java.util.UUID

@Serializable
data class PinDef(
    val id: String = UUID.randomUUID().toString(),
    val letter: String,
    val home: String,
    val title: String,
    val name: String? = null,
)

@Serializable
data class SpaceInfo(
    val id: String,
    val name: String,
    val icon: String? = null,
)

@Serializable
data class DevicePage(
    val url: String,
    val title: String,
)

@Serializable
data class DeviceTabs(
    val name: String,
    val platform: String = "android",
    val at: Double = (System.currentTimeMillis() / 1000.0) - 978_307_200.0,
    val tabs: List<DevicePage> = emptyList(),
)

@Serializable
data class SharedSettings(
    val engine: String? = null,
    val custom: String? = null,
    val suggest: String? = null,
    val look: String? = null,
)

private val deviceFile = Regex("""device\.([A-Za-z0-9_-]+)\.json""")
private val spaceId = Regex("[A-Za-z0-9_-]+")

internal fun peerDeviceId(fileName: String, localId: String): String? =
    deviceFile.matchEntire(fileName)?.groupValues?.get(1)?.takeUnless { it == localId }

internal fun isSyncWebLink(url: String): Boolean {
    val uri = runCatching { URI(url) }.getOrNull() ?: return false
    return (uri.scheme.equals("http", true) || uri.scheme.equals("https", true)) &&
        !uri.host.isNullOrBlank() && uri.userInfo == null
}

// vx-bot/NOTE: Search uses generic file names in a user-chosen folder. Never truncate
// unrelated JSON or discard fields from a newer sync format when writing an update.
internal inline fun <reified T : Any> validateSyncDestination(raw: String) {
    val value = Json.decodeFromString<T>(raw)
    if (value is SharedSettings && value == SharedSettings()) throw SerializationException("Unrecognized settings")
}

/** Search-format sync through Android's Storage Access Framework. */
object FolderSync {
    const val FIRST_SPACE_ID = "00000000-0000-0000-0000-000000000001"

    var others by mutableStateOf<Map<String, DeviceTabs>>(emptyMap())
        private set

    var spaces by mutableStateOf<List<SpaceInfo>>(emptyList())
        private set

    private val operations = Mutex()
    private var readProblem by mutableStateOf<String?>(null)
    private var writeProblem by mutableStateOf<String?>(null)
    val problem: String? get() = readProblem ?: writeProblem

    var deviceId: String = ""
        private set

    var pinsClearedByHand: Boolean
        get() = Store.prefs.getBoolean("sync.pinsCleared", false)
        set(value) = Store.prefs.edit().putBoolean("sync.pinsCleared", value).apply()

    private fun pinSpace(available: List<SpaceInfo>): String {
        val chosen = Prefs.syncSpace
        val id = chosen?.takeIf { available.isEmpty() || available.any { space -> space.id == chosen } }
            ?: available.firstOrNull()?.id ?: FIRST_SPACE_ID
        if (!spaceId.matches(id)) throw SerializationException("Invalid Space identifier")
        return id
    }

    fun init() {
        var id = Store.prefs.getString("sync.deviceId", null)
        if (id.isNullOrBlank()) {
            id = UUID.randomUUID().toString()
            Store.prefs.edit().putString("sync.deviceId", id).apply()
        }
        deviceId = id
    }

    val deviceName: String
        get() = Build.MODEL?.takeIf { it.isNotBlank() } ?: "Android"

    private enum class Operation(val label: String) { READ("read"), WRITE("write") }

    private fun runSync(context: Context, operation: Operation, action: suspend (DocumentFile) -> Unit) {
        if (!Prefs.sync) return
        val folder = Prefs.syncFolderUri
        Store.ioScope.launch(Dispatchers.Main.immediate) {
            operations.withLock {
                if (!Prefs.sync || folder != Prefs.syncFolderUri) return@withLock
                val failure = try {
                    withContext(Dispatchers.IO) {
                        val root = folder?.let { DocumentFile.fromTreeUri(context, Uri.parse(it)) }
                        if (root == null || !root.canRead() || (operation == Operation.WRITE && !root.canWrite())) {
                            throw SecurityException()
                        }
                        action(root)
                    }
                    null
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: SecurityException) {
                    "Pick a sync folder with read and write access."
                } catch (_: SerializationException) {
                    "A sync file has an unsupported format. Choose a dedicated folder."
                } catch (_: Exception) {
                    "Check that the sync folder is available."
                }

                // vx-bot/NOTE: Provider errors can include paths and page data. Log only fixed messages.
                if (BuildConfig.DEBUG) {
                    if (failure == null) Log.d("ArkFolderSync", "${operation.label} succeeded")
                    else Log.w("ArkFolderSync", "${operation.label} failed. $failure")
                }
                if (!Prefs.sync || folder != Prefs.syncFolderUri) return@withLock
                val message = failure?.let { "Sync ${operation.label} failed. $it" }
                when (operation) {
                    Operation.READ -> readProblem = message
                    Operation.WRITE -> writeProblem = message
                }
            }
        }
    }

    fun refresh(
        context: Context,
        onComplete: () -> Unit = {},
        onAdoptPins: (List<PinDef>) -> Unit,
    ) {
        val folder = Prefs.syncFolderUri
        runSync(context, Operation.READ) { root ->
            val files = root.listFiles().mapNotNull { file -> file.name?.let { it to file } }.toMap()
            val foundOthers = LinkedHashMap<String, DeviceTabs>()
            for ((name, file) in files) {
                val id = peerDeviceId(name, deviceId) ?: continue
                foundOthers[id] = Store.json.decodeFromString<DeviceTabs>(readJson(context, file))
            }
            val foundSpaces = files["spaces.json"]?.let {
                Store.json.decodeFromString<List<SpaceInfo>>(readJson(context, it))
            }.orEmpty()
            val foundBookmarks = files["bookmarks.json"]?.let {
                Store.json.decodeFromString<List<Bookmark>>(readJson(context, it))
            }
            val foundSettings = files["settings.json"]?.let {
                Store.json.decodeFromString<SharedSettings>(readJson(context, it))
            }
            val foundPins = if (Prefs.syncPins) {
                files["pins.${pinSpace(foundSpaces)}.json"]?.let {
                    Store.json.decodeFromString<List<PinDef>>(readJson(context, it))
                }
            } else null
            if (foundPins?.any { !isSyncWebLink(it.home) } == true) {
                throw SerializationException("Unsupported pin URL")
            }

            withContext(Dispatchers.Main) {
                if (!Prefs.sync || folder != Prefs.syncFolderUri) return@withContext
                others = foundOthers
                spaces = foundSpaces
                foundBookmarks?.let { incoming ->
                    if (incoming.isNotEmpty() || Bookmarks.emptiedByHand) {
                        Bookmarks.adopt(Bookmarks.union(incoming, Bookmarks.roots))
                    }
                }
                foundSettings?.let { Prefs.adopt(it) }
                if (Prefs.syncPins && !foundPins.isNullOrEmpty()) onAdoptPins(foundPins)
                onComplete()
            }
        }
    }

    fun publish(
        context: Context,
        deviceTabs: DeviceTabs,
        pinDefs: List<PinDef>,
    ) {
        runSync(context, Operation.WRITE) { root ->
            writeJson(context, root, "device.$deviceId.json", deviceTabs)
            if (Prefs.syncPins && (pinDefs.isNotEmpty() || pinsClearedByHand)) {
                writeJson(context, root, "pins.${pinSpace(spaces)}.json", pinDefs)
                pinsClearedByHand = false
            }
            val bookmarks = Bookmarks.roots
            if (bookmarks.isNotEmpty() || Bookmarks.emptiedByHand) {
                writeJson(context, root, "bookmarks.json", bookmarks)
            }
            writeJson(context, root, "settings.json", Prefs.shared)
        }
    }

    private fun readJson(context: Context, file: DocumentFile): String =
        context.contentResolver.openInputStream(file.uri)?.bufferedReader()?.use { it.readText() }
            ?: throw IOException()

    private inline fun <reified T : Any> writeJson(context: Context, dir: DocumentFile, fileName: String, value: T) {
        val content = Store.json.encodeToString(value)
        val existing = dir.findFile(fileName)
        if (existing != null) validateSyncDestination<T>(readJson(context, existing))
        val file = existing ?: dir.createFile("application/json", fileName) ?: throw IOException()
        val stream = context.contentResolver.openOutputStream(file.uri, "wt") ?: throw IOException()
        stream.use { it.write(content.toByteArray(Charsets.UTF_8)) }
    }
}
