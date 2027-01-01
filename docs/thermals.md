# Animated Thermals Layer

The **Thermals** map layer (Pro) models and visualizes local upslope and downslope air currents over real terrain, blended with the hourly wind and cloud-cover forecast.

## How the Model Works

1. **Terrain sampling**: When zoomed in to zoom 12 or closer, `TerrariumDemService` loads 256×256 AWS Mapzen Terrarium elevation tiles (`elev = R * 256 + G + B / 256 - 32768`) and caches them in memory and on disk (`<cache>/thermal_dem/`) so previously viewed areas work offline.
2. **Slope, aspect & curvature**: `ThermalFieldBuilder` samples a Web-Mercator grid covering the visible map viewport (+18% margin) and computes each cell's slope angle, upslope/aspect bearings, and Topographic Position Index (TPI) to distinguish ridges, slopes, draws/valleys, and flat basins.
3. **Solar heating & classification**: Using `AstronomyEngine` (same sun-position engine as Star Finder) and the hourly cloud-cover forecast from `LocationWeatherService`, `ThermalModel` computes solar incidence on each tilted slope:
   - **Rising (orange)**: sun-warmed slopes pulling air upslope (typically mid-morning through late afternoon).
   - **Falling (blue)**: cooling or shaded slopes draining air downslope into draws and hollows (late afternoon through ~2 hours after sunrise), with a soft blue glow where cool air pools in low, flat basins.
   - **Switching (purple)**: transitional periods where currents swirl and reverse.
4. **Wind blending**: Forecast ground wind (topographically adjusted for ridge exposure vs. sheltered hollows) is blended with the thermal field. Above roughly 8–10 km/h ground wind dominates; in light wind thermals decide.

## Rendering & Performance

- **Animated flow mode**: ~1,800 tapered particle streaks (850 in Low Power Mode) stored in normalized Web-Mercator coordinates and rendered with two batched `Canvas.drawVertices` calls per frame. Camera updates flow through a `ValueNotifier<ThermalCamera>` so particles remain locked to terrain through pan, zoom, and rotate at 60 fps without rebuilding the map widget tree.
- **Arrows (static) mode**: Displays a grid of directional terrain-flow arrows with zero animation overhead.
- **Zoom & lifecycle handling**: Smoothly fades out below zoom 12 (showing *"Zoom in closer to see thermals"*), recomputes the flow grid only when the camera settles or forecast time changes, and pauses its ticker when the app is backgrounded or the layer is off.

## Controls & Scent Cones

- Toggle **Thermals** from the **Layers** sheet (Pro).
- Use the floating panel's **Forecast time** slider (up to 24 hours ahead) or quick **Now / First light / Midday / Last light** chips to inspect how a stand hunts across the day.
- The crosshair readout reports the current thermal state, estimated rising/falling switch times, slope steepness, aspect, terrain feature, and forecast wind.
- When **Stand Wind Cones** (or a Hunting Spot card's scent cone) are active alongside Thermals, each stand's scent cone incorporates the local blended wind + thermal direction.
