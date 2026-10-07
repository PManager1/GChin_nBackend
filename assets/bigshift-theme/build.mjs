// Generates theme files for web (Tailwind), iOS (SwiftUI) and Android (Compose) from tokens.json.
// Usage: node build.mjs   (no dependencies)
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';

const t = JSON.parse(readFileSync(new URL('./tokens.json', import.meta.url)));
const roles = Object.keys(t.roles);
const brands = Object.keys(t.brands);
const def = t.defaultBrand;
const others = brands.filter(b => b !== def);
const camel = s => s.replace(/-([a-z])/g, (_, c) => c.toUpperCase());
const pascal = s => s[0].toUpperCase() + camel(s).slice(1);
mkdirSync('dist', { recursive: true });

// ---------- Web: CSS variables + Tailwind ----------
const vars = (o, ind = '  ') => roles.map(r => `${ind}--${r}: ${o[r]};`).join('\n');
let css = `/* Generated from tokens.json by build.mjs. Do not edit by hand. */
/* Brand: <html data-brand="${others.join('|')}"> (default ${def}). Mode: follows the OS, or force with <html data-theme="light|dark">. */

:root {
${vars(t.brands[def].light)}
}
${others.map(b => `:root[data-brand="${b}"] {\n${vars(t.brands[b].light)}\n}`).join('\n')}

@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
${vars(t.brands[def].dark, '    ')}
    color-scheme: dark;
  }
${others.map(b => `  :root[data-brand="${b}"]:not([data-theme="light"]) {\n${vars(t.brands[b].dark, '    ')}\n  }`).join('\n')}
}
:root[data-theme="dark"] {
${vars(t.brands[def].dark)}
  color-scheme: dark;
}
${others.map(b => `:root[data-theme="dark"][data-brand="${b}"] {\n${vars(t.brands[b].dark)}\n}`).join('\n')}
`;
writeFileSync('dist/theme.css', css);

// Tailwind v4 (Phoenix 1.8+): add to app.css after @import "tailwindcss";
writeFileSync('dist/tailwind-v4.css', `/* Generated. In assets/css/app.css: @import "./theme.css"; then paste/import this. */
@theme inline {
${roles.map(r => `  --color-${r}: var(--${r});`).join('\n')}
}
`);
// Tailwind v3: tailwind.config.js -> theme.extend.colors
writeFileSync('dist/tailwind-v3-colors.js', `// Generated. In tailwind.config.js: theme: { extend: { colors: require('./tailwind-v3-colors') } }
module.exports = {
${roles.map(r => `  '${r}': 'var(--${r})',`).join('\n')}
};
`);

// ---------- iOS: SwiftUI ----------
const hex = h => '0x' + h.slice(1).toUpperCase();
writeFileSync('dist/BigShiftTheme.swift', `// Generated from tokens.json by build.mjs. Do not edit by hand.
// Drop into the shared BirdyKit package. Light/dark switch automatically with the system setting.
import SwiftUI
import UIKit

public enum BigShiftBrand: String, CaseIterable { ${brands.map(b => `case ${camel(b)}`).join('; ')} }

public struct BigShiftColors {
${roles.map(r => `    public let ${camel(r)}: Color`).join('\n')}

    public static func forBrand(_ brand: BigShiftBrand) -> BigShiftColors {
        switch brand {
${brands.map(b => `        case .${camel(b)}:
            return BigShiftColors(
${roles.map((r, i) => `                ${camel(r)}: .dynamic(light: ${hex(t.brands[b].light[r])}, dark: ${hex(t.brands[b].dark[r])})${i < roles.length - 1 ? ',' : ''}`).join('\n')}
            )`).join('\n')}
        }
    }
}

// Usage: .environment(\\.bigShift, .forBrand(.${camel(def)})) at the app root,
// then @Environment(\\.bigShift) var colors; Text("Hi").foregroundStyle(colors.ink)
private struct BigShiftKey: EnvironmentKey { static let defaultValue = BigShiftColors.forBrand(.${camel(def)}) }
public extension EnvironmentValues {
    var bigShift: BigShiftColors {
        get { self[BigShiftKey.self] }
        set { self[BigShiftKey.self] = newValue }
    }
}

extension Color {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}
extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
`);

// ---------- Android: Jetpack Compose ----------
const argb = h => '0xFF' + h.slice(1).toUpperCase();
writeFileSync('dist/BigShiftTheme.kt', `// Generated from tokens.json by build.mjs. Do not edit by hand.
package com.bigshift.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

enum class BigShiftBrand { ${brands.map(b => b.toUpperCase()).join(', ')} }

@Immutable
data class BigShiftColors(
${roles.map(r => `    val ${camel(r)}: Color,`).join('\n')}
)

${brands.map(b => ['light', 'dark'].map(m => `val ${pascal(b)}${pascal(m)} = BigShiftColors(
${roles.map(r => `    ${camel(r)} = Color(${argb(t.brands[b][m][r])}),`).join('\n')}
)`).join('\n\n')).join('\n\n')}

val LocalBigShift = staticCompositionLocalOf { ${pascal(def)}Light }

// Usage: BigShiftTheme(brand = BigShiftBrand.${def.toUpperCase()}) { ... }  then LocalBigShift.current.ink
@Composable
fun BigShiftTheme(
    brand: BigShiftBrand = BigShiftBrand.${def.toUpperCase()},
    dark: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    val colors = when (brand) {
${brands.map(b => `        BigShiftBrand.${b.toUpperCase()} -> if (dark) ${pascal(b)}Dark else ${pascal(b)}Light`).join('\n')}
    }
    CompositionLocalProvider(LocalBigShift provides colors, content = content)
}
`);
console.log('Wrote dist/theme.css, tailwind-v4.css, tailwind-v3-colors.js, BigShiftTheme.swift, BigShiftTheme.kt');
