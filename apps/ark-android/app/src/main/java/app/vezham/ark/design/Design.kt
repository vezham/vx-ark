package app.vezham.ark.design

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Search's exact monochrome palette from Design.swift.
 * Every colour is a light/dark pair resolved against the current Look.
 */
@Immutable
data class ArkColors(
    val ground: Color,
    val ink: Color,
    val muted: Color,
    val faint: Color,
    val off: Color,
    val hairline: Color,
    val wash: Color,
    val pinLive: Color,
    val hover: Color,
    val backdrop: Color,
    val isDark: Boolean,
)

private fun gray(white: Float): Color = Color(white, white, white, 1f)

val LightArkColors = ArkColors(
    ground = gray(1.00f),
    ink = gray(0.09f),
    muted = gray(0.55f),
    faint = gray(0.83f),
    off = gray(0.58f),
    hairline = gray(0.91f),
    wash = gray(0.937f),
    pinLive = gray(0.90f),
    hover = gray(0.965f),
    backdrop = gray(0.86f),
    isDark = false,
)

val DarkArkColors = ArkColors(
    ground = gray(0.11f),
    ink = gray(0.93f),
    muted = gray(0.58f),
    faint = gray(0.32f),
    off = gray(0.44f),
    hairline = gray(0.20f),
    wash = gray(0.175f),
    pinLive = gray(0.21f),
    hover = gray(0.15f),
    backdrop = gray(0.04f),
    isDark = true,
)

private val LightMonoMaterial = lightColorScheme(
    primary = LightArkColors.ink,
    onPrimary = LightArkColors.ground,
    primaryContainer = LightArkColors.wash,
    onPrimaryContainer = LightArkColors.ink,
    secondary = LightArkColors.muted,
    onSecondary = LightArkColors.ground,
    secondaryContainer = LightArkColors.wash,
    onSecondaryContainer = LightArkColors.ink,
    background = LightArkColors.ground,
    onBackground = LightArkColors.ink,
    surface = LightArkColors.ground,
    onSurface = LightArkColors.ink,
    surfaceVariant = LightArkColors.wash,
    onSurfaceVariant = LightArkColors.muted,
    surfaceContainerLowest = LightArkColors.ground,
    surfaceContainerLow = LightArkColors.ground,
    surfaceContainer = LightArkColors.ground,
    surfaceContainerHigh = LightArkColors.hover,
    surfaceContainerHighest = LightArkColors.wash,
    outline = LightArkColors.hairline,
    outlineVariant = LightArkColors.hairline,
)

private val DarkMonoMaterial = darkColorScheme(
    primary = DarkArkColors.ink,
    onPrimary = DarkArkColors.ground,
    primaryContainer = DarkArkColors.wash,
    onPrimaryContainer = DarkArkColors.ink,
    secondary = DarkArkColors.muted,
    onSecondary = DarkArkColors.ground,
    secondaryContainer = DarkArkColors.wash,
    onSecondaryContainer = DarkArkColors.ink,
    background = DarkArkColors.ground,
    onBackground = DarkArkColors.ink,
    surface = DarkArkColors.ground,
    onSurface = DarkArkColors.ink,
    surfaceVariant = DarkArkColors.wash,
    onSurfaceVariant = DarkArkColors.muted,
    surfaceContainerLowest = DarkArkColors.ground,
    surfaceContainerLow = DarkArkColors.ground,
    surfaceContainer = DarkArkColors.ground,
    surfaceContainerHigh = DarkArkColors.hover,
    surfaceContainerHighest = DarkArkColors.wash,
    outline = DarkArkColors.hairline,
    outlineVariant = DarkArkColors.hairline,
)

val LocalArkColors = staticCompositionLocalOf { LightArkColors }
val LocalPapered = staticCompositionLocalOf { false }

object Palette {
    val current: ArkColors
        @Composable get() = LocalArkColors.current
}

object Metrics {
    val pill: Dp = 48.dp
    val pillFolded: Dp = 30.dp
    val pillRoom: Dp = 64.dp
    val gap: Dp = 12.dp
    val sidebarWidth: Dp = 264.dp
    val pullReach: Dp = 80.dp
}

object Motion {
    val glide: AnimationSpec<Float> = spring(
        dampingRatio = 0.82f,
        stiffness = 380f,
    )
    val settle: AnimationSpec<Float> = spring(
        dampingRatio = 0.86f,
        stiffness = 440f,
    )
    val bouncy: AnimationSpec<Float> = spring(
        dampingRatio = 0.74f,
        stiffness = 320f,
    )
    val landing: AnimationSpec<Float> = spring(
        dampingRatio = Spring.DampingRatioNoBouncy,
        stiffness = 320f,
    )
    val quick: AnimationSpec<Float> = tween(durationMillis = 140, easing = FastOutSlowInEasing)
}

enum class Look(val rawValue: String, private val englishTitle: String) {
    SYSTEM("system", "Same as device"),
    LIGHT("light", "Light"),
    DARK("dark", "Dark");

    val title: String get() = tr(englishTitle)

    // vx-bot/NOTE: WebView and Dusk need the same theme as Compose for prefers-color-scheme.
    fun applyNightMode() {
        val mode = when (this) {
            SYSTEM -> AppCompatDelegate.MODE_NIGHT_FOLLOW_SYSTEM
            LIGHT -> AppCompatDelegate.MODE_NIGHT_NO
            DARK -> AppCompatDelegate.MODE_NIGHT_YES
        }
        if (AppCompatDelegate.getDefaultNightMode() != mode) {
            AppCompatDelegate.setDefaultNightMode(mode)
        }
    }

    companion object {
        fun fromRaw(raw: String?): Look = entries.firstOrNull { it.rawValue == raw } ?: SYSTEM
    }
}

@Composable
fun ArkTheme(
    look: Look,
    content: @Composable () -> Unit,
) {
    val dark = when (look) {
        Look.SYSTEM -> isSystemInDarkTheme()
        Look.LIGHT -> false
        Look.DARK -> true
    }
    val colors = if (dark) DarkArkColors else LightArkColors
    val materialColors = if (dark) DarkMonoMaterial else LightMonoMaterial
    CompositionLocalProvider(LocalArkColors provides colors) {
        MaterialTheme(colorScheme = materialColors) {
            content()
        }
    }
}

/**
 * Tactile haptics matching Feel in Views.swift.
 */
object Feel {
    private var appContext: Context? = null

    fun init(context: Context) {
        appContext = context.applicationContext
    }

    private fun vibrator(): Vibrator? {
        val ctx = appContext ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            ctx.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private fun pulse(durationMs: Long, amplitude: Int) {
        val v = vibrator() ?: return
        if (!v.hasVibrator()) return
        try {
            v.vibrate(VibrationEffect.createOneShot(durationMs, amplitude.coerceIn(1, 255)))
        } catch (_: Throwable) {
        }
    }

    fun tick(view: View? = null) {
        if (view != null) {
            view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                vibrator()?.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_TICK))
                return
            } catch (_: Throwable) {
            }
        }
        pulse(10, 60)
    }

    fun nudge(view: View? = null) {
        if (view != null) {
            view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                vibrator()?.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK))
                return
            } catch (_: Throwable) {
            }
        }
        pulse(18, 120)
    }

    fun done() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                vibrator()?.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_DOUBLE_CLICK))
                return
            } catch (_: Throwable) {
            }
        }
        pulse(22, 140)
    }

    fun land() {
        pulse(12, 80)
    }

    fun cross() {
        tick()
    }

    fun refuse() {
        val v = vibrator() ?: return
        if (!v.hasVibrator()) return
        try {
            v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 24, 40, 24), intArrayOf(0, 150, 0, 150), -1))
        } catch (_: Throwable) {
        }
    }
}
