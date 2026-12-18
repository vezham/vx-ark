package app.vezham.ark

import android.Manifest
import android.webkit.PermissionRequest.RESOURCE_AUDIO_CAPTURE
import android.webkit.PermissionRequest.RESOURCE_VIDEO_CAPTURE
import app.vezham.ark.browser.mediaAccess
import app.vezham.ark.data.Choice
import app.vezham.ark.data.SitePrefs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MediaPermissionsTest {
    private val site = "https://example.org"
    private val page = "$site/call"
    private val both = arrayOf(RESOURCE_VIDEO_CAPTURE, RESOURCE_AUDIO_CAPTURE)

    @Test
    fun requiresConsentForEveryUnknownDecision() {
        val permissions = mediaAccess(site, page, both, SitePrefs(camera = Choice.ALLOW))!!
        assertEquals(listOf(Choice.ALLOW, Choice.ASK), permissions.map { it.choice })
        assertEquals(listOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO), permissions.map { it.permission })
    }

    @Test
    fun rejectsUnknownResourcesAndDenialsEvenWhenBundled() {
        val allow = SitePrefs(camera = Choice.ALLOW, microphone = Choice.ALLOW)
        assertNull(mediaAccess(site, page, emptyArray(), allow))
        assertNull(mediaAccess(site, page, both + "future.permission", allow))
        assertNull(mediaAccess(site, page, both, allow.copy(microphone = Choice.DENY)))
        assertEquals(listOf(Choice.ALLOW, Choice.ALLOW), mediaAccess(site, page, both, allow)!!.map { it.choice })
    }

    @Test
    fun requiresAnActivePageWithTheSameSecureOrigin() {
        val allow = SitePrefs(camera = Choice.ALLOW, microphone = Choice.ALLOW)
        for (current in listOf(null, "https://www.example.org", "https://example.org:8443", "https://other.org")) {
            assertNull(mediaAccess(site, current, both, allow))
        }
        val insecure = "http://example.org"
        assertNull(mediaAccess(insecure, insecure, both, allow))
    }
}
