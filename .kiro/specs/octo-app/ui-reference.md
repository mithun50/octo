# UI reference (Mochy 8.4.1 values)

Every value below was read from Mochy's Compose source at `eafbbe6` (paths relative to `.reference/mochy/app/src/main/kotlin/com/mochyy/mochymusic/`). Springs are written `(dampingRatio, stiffness)`; convert them with design.md section 6.2. "px" means physical pixels; everything else is dp/sp.

Screenshots of Mochy (from its README) are in `.reference/mochy-shots/` (`f287` player, `f288` home and artist, `f289` library and recap, `f290` settings and audio lab). Octo's brand mark replaces the Mochy logo (assumption A10).

## 1. Theme and type

- Dark only. background/surface #000000, primary #E0E0E0, onPrimary black, primaryContainer #333333, secondary #B0B0B0, secondaryContainer #2C2C2C, surfaceVariant #1A1A1A, all "on" colours white (ui/theme/Theme.kt:51-67). Default theme seed #8E8E8E.
- Every text style: Inter, weight 600, letter spacing -0.05em (ui/theme/Type.kt:34-35).
- Sizes (sp, size/line height): displayLarge 57/64, displayMedium 45/52, displaySmall 36/44, headlineLarge 32/40, headlineMedium 28/36, headlineSmall 24/32, titleLarge 22/28, titleMedium 16/24, titleSmall 14/20, bodyLarge 16/24, bodyMedium 14/20, bodySmall 12/16, labelLarge 14/20, labelMedium 12/16, labelSmall 11/16. Default text style bodyLarge.
- Mono labels (ID card, Audio Lab tags) use the platform monospace font (`FontFamily.Monospace`, 24 call sites).
- Artwork palette (ArtworkPalette.kt:23-56): HSL, saturation clamped 0.25..0.85; accent L 0.72; container S x0.55, L 0.26; surface S x0.35, L 0.11. Neutral: accent white, container white 15%, surface #121212.
- Player colour extractor: 32 colours, 200 px image; `darkenIfTooLight` threshold 0.45, darken 35%, saturation x0.5 (PlayerColorExtractor.kt).
- Dimensions (constants/Dimensions.kt:20-53): nav total 80, slim nav 64, mini player 64, list item 64, list thumb 48, small grid thumb 104, grid thumb 164, album thumb 144, thumbnail corner 6, grid corner 12, player horizontal padding 32, home card corner 25.

## 2. Chrome glass (ui/component/FrostedGlass.kt, GlassKit.kt)

- Colour #131313; blur radius 48 px (x blurStrength/25; clamp 54 on API <= 34); tint same colour at 78%.
- Grain: 64 px tile, seed 0x6A55, half white, half black, random alpha, drawn at 3.5%, HIGH quality only.
- Hairline 2 px white 5%, inset half a stroke. Shadow radius 6.3, black 12%, spread 2. Highlight (lit tab, button press) white 10%.
- Accent wash 55%, tween 500.
- Strong SoCs for HIGH default: sm8350, sm8450, sm8475, sm8550, sm8635, sm8650, sm8750, mt6983, mt6985, mt6989, mt6991; or media performance class >= 31.
- Blur off or below API 31: opaque #131313 pill with hairline and shadow.
- Flat bars (progressive blur off): one blur, 1dp white 16% hairline, scrim 0.45.

## 3. Navigation pill (ui/component/AppNavigation.kt:204-441)

- Height 64, stadium, padding 24 horizontal / 8 vertical (64 + 16 = 80 total), `press3D(maxTilt 4, pressedScale 0.985)`.
- Highlight inset 8, gap 4, row padding 6, height = bar - 16, radius height/2, white 10%.
- Lead edge spring (0.82, 700), trail edge spring (0.82, 320); shown fade tween 200.
- Icons 22 (Home, Search) / 24 (others), white; unlit alpha 0.7 x (1 - lit), lit icon alpha = lit, tween 200. No labels.
- Tab press bounce 0.85.
- Slides down by `totalHeight * playerProgress`.

## 4. Mini pill and sheet (ui/component/BottomSheet.kt, ui/player/MorphingCover.kt)

- Pill 64 tall, corner 20; press tilt 6, scale 0.97, spring (1.0, 420); hairline and shadow gone by progress 0.08.
- Art 48x48 at pill start + 8. Buttons 36 each: skip at right - 12 - 36, play 8 left of skip.
- Text starts 12 after art, ends 10 before first button. Title bodyMedium white; subtitle "artist - album" bodySmall onSurfaceVariant; end fade 0.82 to 1.0; text alpha 1 - progress/0.5.
- Glyph swap: in fade 160 + scale 220 from 0.6; out fade 120 + scale 160 to 0.6. Button highlight corner 22, spill 4.
- Swipe skip: |offset| > w/3, or > 50 px with > 2 px/ms, or fling > 500dp/s; return spring (0.92, 90).
- Dismiss: pull down 48. Open: > 300dp/s up, or slow and > 36. Commit slop 8 (x2 open).
- Release: critically damped, omega max(8.94, v/d) capped 42. Code-driven spring (0.96, 80). Close flick > 900dp/s with 12 travel.
- Background scale 1.10 - 0.10 p; controls alpha (p - 0.25)/0.60.

## 5. Full player

- Handle 100x5, centre 10 below status bar, alpha 0.6 active / 0.15 idle after 4 s; bends to a 44x10 chevron with spring (0.82, 420); touch 150x28 (PlayerHandle.kt:65-98).
- Squared cover corner 22, card gap 20. Song info at x 24, width W - 48. Title bold; artist white 70%; marquee 26dp/s; title end fade 20.
- Format badge: outlined pill "AAC · 44,1 KHz" (see f287 screenshot).
- Seek bar: 28 tall touch, no thumb, inactive white 24%, horizontal padding 36; stretches to 26 with spring (0.45, 420); times alpha 0.85, drop 4 and grow 10% while seeking.
- Spacers 20, 16, 24. Classic transport: button 0.21W (64..96), gap 0.09W (22..40), icon 28; press springs (0.54, 720) and (0.6, 520). Flagship transport: unit W/1172 clamped 0.27..0.42; touch 76.
- Volume bar 76 tall, row 28, icons 18, inactive white 24%, spring (0.6, 500).
- Card stack: card 54 tall, corner 28, peek 9, peek inset 10, art 28, back scale 0.94, flip 70, side margin 26. Next label labelSmall white 50%; title bodyMedium.
- Pages: open spring (0.82, 230), close (1.0, 280), switch tween 420 cubic (0.4, 0, 0.2, 1); rows slide from 120 + 26 per row.
- Backgrounds: dark gradient #2A2A2E / #1A1A1D (0.55) / #0E0E10; blurred cover 28; crossfade 650 fastOutSlowIn.
- Like burst: #FF2D55 / #FF8FAB, heart 104, 8 particles of 14, travel 460 cubic (0.3, 1.22, 0.5, 1), pop cubic (0.34, 1.56, 0.64, 1), scale 1.32 then spring (0.3, 360).

## 6. Lyrics (ui/player/LyricsGlowLine.kt, LyricsScreen.kt)

- 32/40 sp; bold active, semibold others; horizontal padding 44; tap padding 8x4, highlight corner 14.
- Alpha: active 1, upcoming 0.5, past 0.24, other 0.38. Scale: 1.06, 0.98, 0.93, 0.95. Tween 600.
- Blur stages 0, 5, 12 px by distance (0, 1, 2+), tween 350, DECAL.
- Unsung part of the active line 0.58. Sweep soft edge 26 px, lead 6 px. Waiting drop 3.
- Active line at 5.5% height (min 72); bottom padding 55%; recenter 950 cubic (0.5, 0.45, 0, 1); idle 3.5 s. Stagger 55 ms per row, 9 rows.
- Interlude dots: 3 of 12, gap 7, row 56, rest alpha 0.3, filled 0.75 + 0.25 x fill, bob 2600 ms 1.8 height, pop stagger 70 spring (0.55, 260), gaps >= 4000 ms.
- M3 motion: held lift 2.5, zoom 0.075, rise follow 0.08 s, swell 0.2 s; bloom radius 2.6 px, strength 1.6, lag 1.6 chars, span 3.5 chars; fallback glow 0.16.

## 7. Home (ui/screens/HomeScreen.kt, ui/component/HomeCards.kt, HeroCarousel.kt)

- Content inset 36; card spacing 15; card 104 (137 big), corner 25. Section label white 69%, chevron 18 at 55%. Sections spaced 34. Row height 54, row corner 14.
- Hero: height 0.6 screen; slide 1150 cubic (0.32, 0, 0.15, 1); auto-advance 5500; pill 33 tall, white 64% fill, #2F2F2F content; dim 0.36; text bottom 64; label avatar 18 corner 5.
- Top glow: peak alpha 0.9, 12 stops, tween 700, depth topInset + 150.
- Chips: corner 20 selected, 8 otherwise, spring medium bouncy.
- Bones #D9D9D9 22%, shape 20, wave 2000; shimmer 800 linear.

## 8. Other components

- Detail top bar: cubic (0.59, 0.53, 0, 1), morph 1000, fade 300, trigger 48, height 140, back button 36 on black 30%.
- Playlist header gradient black 25% to accent 70% at 0.85; padding 24, bottom 28; actions 44.
- Settings scaffold: padding 20, back 40, expanded header 118, collapsed title scale 0.62, search 52 tall radius 26 #1C1C1E, buttons #2C2C2E. Groups: card corner 20 (grouped 28), cluster #282830 corner 22, rows 20x14, icon tile 32 #E5E5EA with #1C1C1E icon 20.
- Top toast: card #1E1E1E, error #EE5A52, ease cubic (0.2, 0, 0, 1), text 17, enter spring (0.74, medium) + scale from 0.92 over 320; corner 30, min height 68, icon square 46 corner 13; swipe up 28 dismisses.
- Popup sheet: spring no-bounce low; backdrop recede 0.08 scale 0.9; corner 24; margin 18; max width 380; handle 36x4 at 40%; max height 86%.
- Swipe actions: queue #34C759, save #9B72F2, download #0A84FF, play next #FF9F0A, playlist #FF375F, details #5AC8FA, remove #FF453A; threshold 0.3W (100..150), resistance 0.35.
- Press bounce: spring (1.0, 1600) in, tween 70 then (0.38, 520) out. Press3D: tilt 7, scale 0.97, spring (1.0, 420).
- Tab slide: width/8 + fade 200. Detail pages: fade in 300, pop scale-out 260 + fade 180.
- Animation speed steps 0.5 to 2; 0 disables.
