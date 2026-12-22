# liquid_glass_widgets 1.25.3

Runtime files and licenses from the [pub.dev release](https://pub.dev/packages/liquid_glass_widgets/versions/1.25.3).

Examples, screenshots, and contributor tooling are omitted.

## Raynotes patches

Raynotes patches pull-down and context menu insets and draws the highlight on the row so it follows the row's layout. The reduced-transparency path uses solid menu and alert surfaces. Menu rows and alert text fade during the spring without a blur pass.

- `GlassFrostedScope` lets Raynotes opt into static frosted chrome and overlay platters. On native platforms the fill paints over a Gaussian blur (sigma 12) and joins the enclosing `GlassBackdropGroup` read. On web the frost uses an opaque gradient and keeps its rim and shadow. Reduced transparency uses a flat, opaque fill. A repaint boundary isolates the context menu preview.
- Inherited settings use direct typed lookups. Build-time consumers still subscribe to changes. Event handlers and diagnostics read motion and glass settings without subscribing.
- On web the modal barrier provides separation for solid sheets without drawing a sheet-sized drop shadow during the slide.
- A context menu action runs once per tap. The menu's global glide listener and the action's own tap both handled the same pointer up, so a tap ran the action twice and the second pop closed the page under the menu.
- `GlassIconButton.glowRadius` is in logical pixels, as documented, and null uses the native glow. Upstream passed its default of 20 to `GlassButton`, which reads the radius as a multiple of the button size. Each press then blurred a circle about 900 points across, which cost several hundred milliseconds of GPU time and about 1 GB of offscreen memory on a 1080 × 2400 screen.
- Shader loads share in-flight futures and cache compiled programs. The initializer draws a small sample with the standard glass shader before the first frame. The standard renderer reuses its paint, tint, and backdrop layer and skips the shader when the surface is invisible, empty, or outside the paint clip.
