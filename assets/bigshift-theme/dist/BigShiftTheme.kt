// Generated from tokens.json by build.mjs. Do not edit by hand.
package com.bigshift.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

enum class BigShiftBrand { ORANGE, GREEN }

@Immutable
data class BigShiftColors(
    val bg: Color,
    val surface: Color,
    val ink: Color,
    val muted: Color,
    val line: Color,
    val accent: Color,
    val accentFg: Color,
    val accentInk: Color,
    val hot: Color,
    val good: Color,
    val paper: Color,
    val tint: Color,
)

val OrangeLight = BigShiftColors(
    bg = Color(0xFFF6F5F3),
    surface = Color(0xFFFFFFFF),
    ink = Color(0xFF1B1714),
    muted = Color(0xFF6E665E),
    line = Color(0xFFE8E3DD),
    accent = Color(0xFFF26B1D),
    accentFg = Color(0xFFFFFFFF),
    accentInk = Color(0xFFC0500C),
    hot = Color(0xFFD7261E),
    good = Color(0xFF1F8A4C),
    paper = Color(0xFFFFFCF8),
    tint = Color(0xFFFFF0E4),
)

val OrangeDark = BigShiftColors(
    bg = Color(0xFF141210),
    surface = Color(0xFF1F1B18),
    ink = Color(0xFFF4EFEA),
    muted = Color(0xFFA9A097),
    line = Color(0xFF352F2A),
    accent = Color(0xFFFF8233),
    accentFg = Color(0xFF1A0D03),
    accentInk = Color(0xFFFF9C5C),
    hot = Color(0xFFFF6A5E),
    good = Color(0xFF52C68E),
    paper = Color(0xFF231F1B),
    tint = Color(0xFF33241A),
)

val GreenLight = BigShiftColors(
    bg = Color(0xFFF3F5EF),
    surface = Color(0xFFFFFFFF),
    ink = Color(0xFF15211B),
    muted = Color(0xFF5A6A61),
    line = Color(0xFFD6DDD3),
    accent = Color(0xFF1E6E47),
    accentFg = Color(0xFFFFFFFF),
    accentInk = Color(0xFF1E6E47),
    hot = Color(0xFFD9482B),
    good = Color(0xFF1E6E47),
    paper = Color(0xFFFBFAF4),
    tint = Color(0xFFE3EEE6),
)

val GreenDark = BigShiftColors(
    bg = Color(0xFF101713),
    surface = Color(0xFF18221C),
    ink = Color(0xFFE8EEE9),
    muted = Color(0xFF9AABA1),
    line = Color(0xFF2C3A32),
    accent = Color(0xFF4CC08A),
    accentFg = Color(0xFF0C1510),
    accentInk = Color(0xFF4CC08A),
    hot = Color(0xFFFF7A5C),
    good = Color(0xFF4CC08A),
    paper = Color(0xFF1D2821),
    tint = Color(0xFF1F3328),
)

val LocalBigShift = staticCompositionLocalOf { OrangeLight }

// Usage: BigShiftTheme(brand = BigShiftBrand.ORANGE) { ... }  then LocalBigShift.current.ink
@Composable
fun BigShiftTheme(
    brand: BigShiftBrand = BigShiftBrand.ORANGE,
    dark: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    val colors = when (brand) {
        BigShiftBrand.ORANGE -> if (dark) OrangeDark else OrangeLight
        BigShiftBrand.GREEN -> if (dark) GreenDark else GreenLight
    }
    CompositionLocalProvider(LocalBigShift provides colors, content = content)
}
