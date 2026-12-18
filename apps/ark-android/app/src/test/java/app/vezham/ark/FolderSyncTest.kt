package app.vezham.ark

import app.vezham.ark.data.Bookmark
import app.vezham.ark.data.DeviceTabs
import app.vezham.ark.data.PinDef
import app.vezham.ark.data.SharedSettings
import app.vezham.ark.data.isSyncWebLink
import app.vezham.ark.data.peerDeviceId
import app.vezham.ark.data.validateSyncDestination
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class FolderSyncTest {
    @Test
    fun syncLinksRequireWebAddressesWithoutCredentials() {
        for (link in listOf("https://example.org", "http://localhost:8080/a?q=hello%20there")) {
            assertEquals(true, isSyncWebLink(link))
        }
        for (link in listOf("https://person:secret@example.org", "file:///test", "javascript:void(0)", "https:foo")) {
            assertEquals(false, isSyncWebLink(link))
        }
    }

    @Test
    fun readsOnlyPeerDeviceFiles() {
        assertEquals("other-id", peerDeviceId("device.other-id.json", "local"))
        assertNull(peerDeviceId("device.local.json", "local"))
        assertNull(peerDeviceId("device..json", "local"))
        assertNull(peerDeviceId("device.other-id.backup.json", "local"))
        assertNull(peerDeviceId("ark-browser-sync-v1-test-id.json", "local"))
    }

    @Test
    fun acceptsExistingSearchDocuments() {
        validateSyncDestination<SharedSettings>("""{"look":"system","engine":"google"}""")
        validateSyncDestination<DeviceTabs>("""{"name":"Phone","tabs":[]}""")
        validateSyncDestination<List<Bookmark>>("""[{"title":"Home","children":[]}]""")
        validateSyncDestination<List<PinDef>>("""[{"letter":"A","home":"https://example.org","title":"A"}]""")
    }

    @Test
    fun rejectsUnrelatedMalformedAndNewerDataBeforeOverwrite() {
        for (raw in listOf("{}", "{", """{"theme":"dark"}""", """{"look":"dark","newField":true}""")) {
            assertThrows(SerializationException::class.java) {
                validateSyncDestination<SharedSettings>(raw)
            }
        }
        assertThrows(SerializationException::class.java) {
            validateSyncDestination<List<Bookmark>>("""[{"title":"Keep","unsupported":"value"}]""")
        }
    }
}
