# ScanSpace renovation phase: competitor and trade-rules research
*16 Dec 2026. Confidence: High for the Apple API section, Medium for trade constants, Low to Medium for competitor internals.*

## Read this first: how far the evidence goes

- **Only `developer.apple.com` was reachable from this session.** Every Apple claim below was read directly from the page.
- **Everything else comes from search-result extracts, not full pages.** The proxy blocked help.magicplan.app, apps.apple.com, learn.poly.cam, reddit.com and all manufacturer and retailer sites. I cite the URL each extract came from, but I did not read those pages in full.
- **No Reddit thread was retrieved**, despite three attempts. Review evidence is App Store review aggregators, blogs and vendor forums.
- **No standards body or trade association text was retrieved.** EN 233, EN 235, BS 5385 and the Tile Association returned only catalogue entries. The constants rest on manufacturers (CIN, Dulux/AkzoNobel, Egger, Mapei, Topps Tiles, Sherwin-Williams) plus retailer and calculator consensus.
- To close these gaps, allow help.magicplan.app, learn.poly.cam, apps.apple.com, reddit.com, cin.com, leroymerlin.pt and quick-step.co.uk in the session's network settings.

## Executive summary

1. **Material estimation is thin everywhere, so it is the opening.** magicplan's Estimator is a price-list-times-quantity tool for US contractors. focalScan is the only scan-to-materials consumer app found; it is US-centric (400 sq ft/gal, a fixed 10% waste) and has 3 ratings. Nobody found does EU-metric estimation with strip-method wallpaper, pack rounding and per-pattern waste.
2. **The trade rules are simple and consistent enough to hard-code as editable defaults.** The real EU/US differences are paint coverage units, wallpaper roll size and method (strip count versus usable-yield tables), and pack rounding.
3. **Post-scan correction is the most complained-about area.** The pattern users praise is: tap a dimension, type the value, the dimension locks, and a Bluetooth laser can feed it. Complaints centre on walls that cannot be moved, locked walls moving, and no per-wall thickness.
4. **Apple has no RoomPlan-specific relocalisation API.** The supported path is still ARKit `ARWorldMap`, and it only works if the camera sees features captured in the original session. I found no iOS 26 or 27 RoomPlan additions.
5. **Common format set:** PDF, PNG/JPG, SVG, DXF and CSV, with IFC on higher tiers and DWG only through services. Residential plans in Europe are drawn at 1:50 or 1:100.

---

## 1. Material quantity calculation

### 1.1 How the apps do it

**magicplan (Estimator)**
- It "uses dimensions from your sketches and automatically compiles pricing from your price list" (https://magicplan.app/blog/estimating-software).
- Line items can be materials, labour or services, from predefined categories or custom (https://help.magicplan.app/order-materials).
- The total sums as you enter quantity and unit price; cost rules such as taxes or discounts can be added (https://help.magicplan.app/estimate-materials-and-costs).
- Price lists are custom or imported and managed in the cloud Price List Manager (https://help.magicplan.app/create-and-import-your-own-price-list). Built-in Craftsman Book lists are US only (https://help.magicplan.app/estimate-plan).
- Opening deduction is documented only for the Xactimate export: a per-opening "Deduct" property, or Xactimate's preference (https://help.magicplan.app/deduct-openings-and-reference-blocks-in-xactimate).
- **Not confirmed:** the Estimator's own quantity formulas, any waste-factor field, and whether it deducts openings itself.

**focalScan, "LiDAR Room Scan: Paint & Paper"** (https://apps.apple.com/app/id6755936347, listing read via search extract)
- Outputs: paint gallons, floor area, tile counts, trim linear feet, wallpaper roll counts, wall area totals, and a PDF report. Manual room entry gives the same estimates without LiDAR.
- Paint: default coverage 400 sq ft/gal, choice of walls to include, door and window deduction, 1 to 3 coats, "10% waste factor built in".
- Tile: tile size (presets for subway, 12x12, plank, large format, or custom), tiles per box, layout (straight set, running bond).
- **Not confirmed:** tile waste by layout, and any wallpaper pattern-repeat input.
- Rating is 3.7 from 3 ratings, so it is a small player.

### 1.2 Paint

- **Formula:** litres = net area × coats ÷ coverage (m²/L per coat), rounded up to can sizes. Dulux states the same method (https://www.dulux.com.au/services/paint-calculator/).
- **Coverage, EU labels (per coat):**
  - CIN Vinylsoft 10-240: 12 to 16 m²/L per coat, 2 to 3 coats (https://idoctec.cin.com/Home/Document/10250-DEC-CIN-BT-PT and sibling data sheets on idoctec.cin.com).
  - CIN Vinylmatt 10-250: "6,5 m²/L (2 demãos)", which is 13 m²/L per coat (same source).
  - CIN Emuldis Extra Mate: 11 to 15 m²/L per coat.
  - Dulux UK consumer matt: "up to 13 to 14 m²/L", 2 coats (https://www.dulux.co.uk/en/products/dulux-matt). One page calls this "an estimate based on 2 coats", so whether it is per coat is ambiguous.
  - Dulux Trade Vinyl Matt: up to 17 m²/L (https://msp.images.akzonobel.com/prd/dh/eukddc/documents/36/29/0e/0c/dt_411_vinyl_matt.pdf).
  - UK retailer calculators use a conservative 10 m²/L (https://www.wickes.co.uk/calculators/paint-calculator).
- **Coverage, US:** 350 to 400 sq ft per gallon (https://sherwin-williams.com/en-us/color/color-tools/paint-calculator). By my conversion that is about 8.6 to 9.8 m²/L.
- **Coats:** 2 is the universal default; CIN lists 2 to 3.
- **Openings:**
  - Subtract actual door and window areas; Sherwin-Williams says "large" ones (https://www.sherwin-williams.com/homeowners/how-to/painting/interior-painting-how-tos/interior-planning/how-much-paint-to-buy-video).
  - US shortcut: 20 sq ft per door, 15 sq ft per window (https://www.dummies.com/article/home-auto-hobbies/home-improvement-appliances/walls-painting/estimating-how-much-paint-to-buy-198955).
  - Portuguese-language guidance (Brazilian sources) says small openings are often not deducted and the surplus covers reveals and touch-ups (https://calculacentro.com/calculadora/tinta).
- **Waste:** about 10% for losses and touch-ups in Portuguese-language guides; focalScan builds in 10%.
- **EU versus US:** litres and m²/L against gallons and sq ft/gal; EU cans are typically 0.75, 1, 2.5, 4/5, 10 and 15 L. The can sizes are my general knowledge, not confirmed in this session.

### 1.3 Wallpaper

- **Roll sizes:**
  - Euro roll: 0.53 m × 10.05 m, about 5.33 m², as listed on Leroy Merlin Portugal products (https://www.leroymerlin.pt/produtos/papel-de-parede-pintado-paille-0-53-x-10-05-m-paper-6-inspire-90466708.html).
  - EN 233:2016 has a dimensions clause (5.2), but I could not read the figures.
  - US double roll varies by brand: 20.5 to 27 in wide, 27 to 33 ft long, about 55 to 70 sq ft (https://www.selectedwallpapers.com/pages/european-rolls-vs-double-rolls, https://decoratorsbest.com/pages/wallpaper-guide). Roughly one euro roll equals one US double roll.
  - Wider non-woven rolls (1.06 m) also exist; that is my general knowledge, not sourced here.
- **Strip-count method (EU practice):**
  1. strips = ceil(wall run ÷ roll width)
  2. cut length = wall height + trim allowance, rounded up to a multiple of the pattern repeat
  3. strips per roll = floor(roll length ÷ cut length)
  4. rolls = ceil(strips ÷ strips per roll), plus a reserve roll
  
  Sources: https://www.deutschland-rechner.de/tapeten-rechner, https://www.omnicalculator.com/pt/construcao/calculadora-papel-de-parede.
- **Trim allowance:** 5 to 10 cm per strip, depending on source; 10 cm in the deutschland-rechner method.
- **Pattern match:**
  - Straight match: round the cut length up to a whole repeat.
  - Offset (half-drop), labelled like "64/32" (repeat 64 cm, offset 32 cm): calculators add half a repeat to each cut length (https://ikaldata.github.io/100-Calculators/calculators/wallpaper-roll-calculator/).
  - Free match: no allowance. A German guide gives 4 strips per euro roll at 2.50 m with free match, and only 3 with a pattern or a higher room (https://www.sanier.de/malerarbeiten/tapete/die-anzahl-der-benoetigten-tapetenrollen-berechnen).
  - **No authoritative offset-match formula was found.**
- **Quick check rule (German):** rolls ≈ perimeter × height ÷ 5 (https://www.baur.de/cms-images/production/2021-05/renovieren-ratgeber-tapetenkunde.pdf). It tends to underestimate patterned papers.
- **Openings, three schools:**
  - Do not deduct, because the paper is cut around them (https://www.bobvila.com/articles/how-to-measure-for-wallpaper/).
  - Deduct by count: half a roll per standard door or window, or one double roll per five openings (https://www.skypoint.com/members/mrh/decor_wall_estimate.html, https://ballarddesigns.com/wcsstore/images/BallardDesigns/pdfs/Wallpaper.pdf).
  - Deduct area: 15 sq ft per average opening (https://interiordecorating.com/help/how-much-wallpaper.asp).
- **US method differs:** area ÷ usable yield per single roll, by repeat. Sherwin-Williams gives 25 sq ft at 0 to 6 in, 22 at 7 to 12 in, 20 at 13 to 18 in, 18 at 19 to 23 in (https://www.sherwin-williams.com/homeowners/how-to/wallpapering-how-tos/sw-article-dir-howtoestimate).

### 1.4 Tile

- **Formula:** pieces = ceil(area ÷ piece area × (1 + waste)), then round up to whole boxes (https://calculacentro.com/calculadora/piso-azulejo). For walls, compute each wall and deduct doors and windows.
- **Waste by pattern (retailer and calculator consensus, no standards text):**

| Pattern | Allowance | Source |
|---|---|---|
| Straight / stack | 10% (5 to 10% for large simple rooms) | https://tileshoppes.com/blogs/posts/the-10-waste-rule-for-flooring |
| Brick bond | 10% | https://www.toppstiles.co.uk/knowledge-base/what-different-laying-patterns-are-there |
| Diagonal 45° | 15% (range 15 to 20%) | https://tile-flooring-calc.pages.dev/how-much-waste-to-add-tile.html |
| Herringbone | 20% (range 15 to 25%) | https://www.flooringclarity.com/how-much-extra-tile-herringbone-pattern/ |

- Add about 5% for alcoves or obstacles, per the same calculator sources. Portuguese-language sources (Brazilian) give 10% straight and 15 to 20% diagonal.
- **Grout (Mapei Ultracolor Plus):** kg/m² = (A + B) ÷ (A × B) × C × D × 1.6, with A and B the tile sides, C the tile thickness and D the joint width, all in mm (https://www.mapei.com/it/en/ultracolor-plus). The extract was garbled, so verify against the data sheet. The 1.6 looks like density in kg/L; that is my inference. Mapei recommends 5 to 10% overage (https://www.mapei.com/eg/en/tools-and-downloads/tools/product-calculator/grouts).
- The joint width barely changes the tile count. It matters for grout quantity and layout drawing only. That is my reasoning, not a sourced rule.

### 1.5 Laminate and plank flooring

- **Formula:** packs = ceil(area × (1 + waste) ÷ m² per pack).
- **Waste:**
  - Egger support: 5% average offcut for a normal lay in a square or rectangular room (https://support.egger.com/hc/en-us/articles/360001076658-How-much-material-waste-should-be-considered-when-buying-Flooring).
  - Egger blog: 10% "for waste and mistakes" (https://www.egger.com/en/blog/how-much-laminate-flooring-do-i-need?country=GB).
  - Diagonal, L-shaped rooms or many alcoves: 15%. Herringbone: 15 to 20% (https://www.toppstiles.co.uk/knowledge-base/how-to-fit-herringbone-laminate-flooring and calculator sources).
  - Quick-Step's own figure could not be read.
- **Pack sizes:** Egger packs run from about 1.22 to 2.54 m², commonly 1.99 m² (Egger blog above). Always take the value from the product.

### 1.6 Skirting

- **Rule:** length = room perimeter minus door opening widths, plus waste, then ceil to whole boards (https://tradecalcs-duu.pages.dev/flooring/skirting-board-calculator).
- **Door deduction:** sources differ between the full frame width and about 0.8 m per door.
- **Waste:** 10% is common; one source says 5 to 8%.
- **Board lengths vary** (2.4 m, 3 m and 3.6 m are all cited), so make it an input.
- No Portuguese source for "rodapé" was found.

---

## 2. Post-scan editing

**magicplan**
- Tap the dimension to type a value, or drag the wall. A typed dimension locks and shows a lock icon. A Bluetooth laser can feed values (https://help.magicplan.app/change-dimensions-of-your-floor-plan).
- Ceiling height is set per floor or per room; a room set first keeps its own value (https://help.magicplan.app/setting-the-ceiling-height-for-a-specific-floor).
- Help articles exist for exterior and interior wall thickness, a Square Room feature, and measuring object-to-wall distance, but I could not read them.
- Splitting a room means adding a new room, not a wall (https://help.magicplan.app/magicplan-floor-plan-editor-faq).
- LiDAR scan detects walls, ceilings, doors, windows and electrical outlets (https://help.magicplan.app/release-2022-16-0).

**Polycam (Floorplan Editor, beta, app 5.2.8 and later)**
- Add a wall by start and end point. Insert doors and windows from an asset library onto a wall, drag them along the wall, and resize them (https://learn.poly.cam/hc/en-us/articles/44278971384852).
- Marketing says you can move, resize or delete walls (https://poly.cam/floor-plans).
- Windows entirely above the cut height do not appear.
- **Not confirmed:** snapping behaviour and room merging.

**RoomScan Pro**
- Supports Bosch and Leica Bluetooth lasers. Offers a "thick walls" export in beta. The developer recommends its own LiDAR mode over Apple RoomPlan mode for complex shapes and many rooms (https://apps.apple.com/us/app/-/id1504050801).

**What users complain about and praise**
- magicplan: "you can't edit the placement of the walls or edges"; LiDAR confuses a cabinet corner with a room corner; corners behind furniture are missed; position is lost after a few rooms; "editing plans is nothing short of painful" (https://contractortoolstack.com/software/magicplan/, https://apps.apple.com/us/app/magicplan/id427424432?see-all=reviews).
- magicplan: users want per-wall thickness; adding diagonal dimensions moves already locked walls; the elevation view does not show distances between objects (App Store reviews, via search extract).
- Polycam: a designer's case study says wrongly detected walls, openings and furniture could not be fixed and cites 3,047 support tickets. This is self-reported (https://www.yu-lucy.com/work/floorplan-editor). Reviews mention "garbled" room scans (https://appsupports.co/1532482376/polycam-lidar-3d-scanner/negative-reviews).
- RoomScan Pro: "the editor is so terrible that I just ended up trying to rescan"; "MagicPlan is better at editing" (https://justuseapp.com/en/app/1504050801/roomscan-pro-lidar-floor-plans/reviews).
- Praise: LiDAR plus a laser check. A 2021 test found LiDAR alone was within about 150 mm in a large room and "spot-on" with a Bluetooth laser (https://mavricresearch.com/2021/02/02/more-lidar-contenders-how-do-they-measure-up%F0%9F%93%8F/). That test is old.

---

## 3. Floor plan export

| App | Formats | Source |
|---|---|---|
| magicplan | PDF, JPG, PNG, SVG, CSV, DXF, OBJ, USDZ; IFC on the Report plan; estimate as PDF or XLS; statistics as CSV or PDF; ESX for Xactimate | https://help.magicplan.app/sketch-plan, https://help.magicplan.app/report-plan, https://help.magicplan.app/export-formats |
| Polycam | Floor plan: PDF, PNG, DXF (layered), SVG, CSV. IFC on Business and Enterprise. No direct DWG. Meshes: OBJ, DAE, FBX, GLTF, STL, USDZ | https://learn.poly.cam/hc/en-us/articles/27756102599572, https://poly.cam/blog/scan-to-dwg-export-floor-plans-for-autocad-workflows |
| RoomScan Pro | PDF, DXF, IFC, ESX, OBJ, ZIP with photos. Secondary sources only; CSV not confirmed | https://www.saasworthy.com/product/roomscan-pro |
| CubiCasa | JPG, PNG, SVG, PDF home report; paid GLA report. DXF, DWG and IFC not confirmed | https://www.sourceforge.net/software/product/RoomScan-Pro (comparison listing), https://www.softwareadvice.com/za/virtual-tour/cubicasa-profile/ |
| Canvas / Twindo | 2D AutoCAD DWG plus PDF; 3D for SketchUp, Revit, Archicad and others; human-reviewed, days of turnaround. IFC not confirmed | https://twindo.com/pricing/, https://illustrarch.com/articles/design-softwares/110335-canvas-occipital-review.html |

**What goes in a contractor-ready plan** (blog-level sources; no tradesperson forum thread was retrieved)
- Room length and width, ceiling height, window and door sizes and positions including sill height, door swings, positions of outlets and switches, existing plumbing for kitchens and baths, and floor area per room (https://www.arcsite.com/blog/floor-plan-vs-floor-plan-for-contractors-what-to-include, https://measurefloorplan.com/learn/measure-floor-plan-for-renovation).
- Contractors work to roughly 1/4 to 1/2 inch; more precision "can make your measurements look unreliable" (https://www.ebyapps.com/blog/contractor-measurement-sharing).
- A UK builder says a floor plan suits early estimates only, and that they re-measure on site before a final quote (https://www.rcbgroup.co.uk/knowledge/measuring-up-for-an-extension).
- magicplan's sketch PDF is "a plan with dimensions"; its exported estimates cannot include the floor plan sketch (https://help.magicplan.app/price-list-manager).

**Scale and paper**
- Floor plans are commonly 1:50 or 1:100; 1:50 for houses and small buildings (https://www.designingbuildings.co.uk/wiki/Scale_drawing).
- ISO 5455 requires the word "SCALE" or the local equivalent ("ESCALA") followed by the ratio (https://www.iso.org/standard/11500.html).
- **Not confirmed:** paper size conventions and Portugal-specific practice. By my arithmetic, a 12 m × 9 m flat at 1:50 is 24 × 18 cm and fits A4, and larger flats need A3 or 1:100.

---

## 4. Shopping list and cost estimate

- **magicplan** is the only one with real costing: price list items (materials, labour, services), quantities from the sketch, cost rules for tax and discount, estimate templates, and export as PDF or XLS with logo, terms and notes (https://help.magicplan.app/estimate-plan, https://help.magicplan.app/export-formats).
- A user request on magicplan's board says the Excel export loses the PDF's structure: no grouping by area, no subtotals, no tax or final total (https://magicplan.canny.io/feature-requests/p/mejoras-al-modulo-de-presupuesto-estimate-decimales-tasas-visibles-logica-de-cal).
- The "PRO Estimate+" add-on is advertised at $199/month with instant takeoff and material calculations (https://magicplan.app/estimate/pro-plus).
- **focalScan** gives quantities and a PDF only; no prices were found.
- Web renovation planners (Reno, Archloom) link products and track budget against a total (https://www.renovatewithreno.co.uk/floor-planner, https://archloom.app/).
- **Not confirmed:** how magicplan binds a line item to a drawn object or surface.

---

## 5. AR furniture try-on on iOS

**APIs (all read directly on developer.apple.com)**
- **AR Quick Look:** places `.usdz` or `.reality` content on any surface ARKit finds; the user moves and scales it by touch. `ARQuickLookPreviewItem` can disable scaling (https://developer.apple.com/documentation/arkit/previewing-a-model-with-ar-quick-look). You do not control the session, anchors or persistence.
- **RealityKit scene understanding:** `.occlusion` hides parts of virtual objects behind reconstructed geometry; `.collision`, `.physics` and `.receivesLighting` also exist (https://developer.apple.com/documentation/realitykit/arview/environment-swift.struct/sceneunderstanding-swift.struct/options-swift.struct). Scene reconstruction is set through `ARWorldTrackingConfiguration.sceneReconstruction` (https://developer.apple.com/documentation/arkit/arworldtrackingconfiguration).
- **RoomPlan with your own ARSession:** `RoomCaptureSession(arSession:)` and `stop(pauseARSession: false)` keep the AR session alive after scanning (https://developer.apple.com/documentation/roomplan/roomcapturesession).
- iOS 26 RealityKit added `SpatialTrackingSession` for direct access to ARKit anchor data (https://developer.apple.com/videos/play/wwdc2025/287); I saw this in a search extract only.

**Relocalising a previously scanned RoomPlan room**
- **Supported only through ARKit `ARWorldMap`.** `CapturedRoom` is Codable and exports USDZ, but has no relocalisation API. The RoomPlan framework page lists no persistence or anchor symbol (https://developer.apple.com/documentation/roomplan, https://developer.apple.com/documentation/roomplan/capturedroom).
- **How it works:** save the map with `getCurrentWorldMap`, archive it, set `initialWorldMap` on a new configuration, and wait for tracking to go from `.limited(.relocalizing)` to `.normal`. Saved `ARAnchor`s come back in the original coordinate space (https://developer.apple.com/documentation/arkit/arworldmap, https://developer.apple.com/documentation/arkit/saving-and-loading-world-data).
- **RoomPlan's own guidance** uses this to continue a multi-room scan after an interruption: ask the person to "return to their prior location" (https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure).
- **Limits:**
  - Relocalisation "is more likely to succeed if the user moves to areas … visited during the previous session"; Apple's sample shows a snapshot of the saved view to help.
  - An Apple DTS engineer (Jan 2024): the map "needs to see features from something that it saw when it was captured" (https://developer.apple.com/forums/thread/744206). Moving furniture or changing lighting between sessions will therefore hurt; that is my inference.
  - "Tracking can no longer be resumed once you pause the session" (ARWorldTrackingConfiguration page).
  - An unanswered Nov 2024 thread reports world tracking lost when a new `RoomCaptureView` is created on the same ARSession (https://developer.apple.com/forums/thread/769230).
- **iOS 26 / 27:** I found no RoomPlan additions. A forum thread says WWDC25 had no mention of RoomPlan, and a forum post reports a RoomPlan crash during scanning on iOS 27.0 to 27.2 (https://developer.apple.com/forums/tags/room-plan, search extract). The RoomPlan docs page still shows the iOS 17 era symbol set.
- **Practical implication (my inference):** to align a stored room with a later AR session, save an `ARWorldMap` at scan time and store the room in that map's coordinate space. Offer manual alignment as a fallback.

**Leading apps and user complaints**
- IKEA Kreativ uses LiDAR where present and a photographic wide-angle scan otherwise, and can erase existing furniture (https://www.ikea.com/fi/en/customer-service/knowledge/articles/ff043ec6-3527-4de3-96e2-9368671ec281.html). TechCrunch notes live AR is faster but less lifelike.
- Planner 5D has an iOS-only LiDAR scan and AR try-on (https://support.planner5d.com/en/articles/7244303-ar-try-on-tool-ios).
- Developers cannot control occlusion in AR Quick Look (https://developer.apple.com/forums/thread/771042). An iOS 18 regression broke occlusion for alpha-blended USDZ (https://developer.apple.com/forums/thread/764018).
- **Not found:** user-review evidence on drift or scale errors in furniture AR apps.

---

## 6. Gaps

- **EU-metric material estimate from a scan.** Strip-method wallpaper with pattern repeat, pack and can rounding, per-pattern waste. No app found does this.
- **Reliable wall correction.** Move walls and corners, per-wall thickness, locks that hold. These are the most concrete complaints in section 2.
- **Outlets, switches and plumbing points.** magicplan auto-detects outlets and lets you place electrical and plumbing objects but has no wiring layouts (https://help.magicplan.app/magicplan-floor-plan-editor-faq). Web tools (RoomSketch3D, Reno) offer symbol packs and an "electrics mode"; no mobile LiDAR app found does this well.
- **Estimate with the plan in one document.** magicplan cannot include the sketch in estimate exports.
- **Budget tracking tied to the plan** exists only in web planners.
- **Before/after comparison:** no app found offers it. Demand is unverified.
- **Laser-verified dimensions:** praised wherever present.

---

## (a) Recommended features for "finishes and material estimate"

1. Per-surface finish assignment: each wall face, floor, ceiling, and skirting run per room.
2. Net area engine: wall area minus openings, with a per-material deduction policy.
3. Calculators for paint, wallpaper (strip method), tile (plus grout), plank flooring and skirting, all with editable defaults and an "assumptions" line in the output.
4. Purchase rounding to cans, rolls, boxes and boards, showing net quantity, waste and bought quantity separately.
5. Optional unit price per item, giving a bill of quantities grouped by room, with subtotals and total. Export PDF and CSV; this fixes the grouping complaint against magicplan's XLS.
6. Estimate PDF that includes the dimensioned plan at 1:50 or 1:100 with "ESCALA 1:50", room areas, wall lengths, opening sizes and ceiling height.
7. Typed, lockable dimensions on walls as the correction mechanism, so estimates rest on verified lengths.

**Default constants**

| Constant | Default | Source | Confidence |
|---|---|---|---|
| Paint coverage | 12 m²/L per coat, editable | CIN data sheets (11 to 16); Dulux UK 13 to 14 "up to" | Medium; product-dependent |
| Paint coats | 2 | CIN, Dulux | High |
| Paint waste | 10% | focalScan, Portuguese-language guides | Low to Medium |
| Paint openings | Deduct actual door and window area; option to ignore openings under about 1 m² | Sherwin-Williams, calculacentro | Medium; the threshold is my suggestion |
| Wallpaper roll | 0.53 m × 10.05 m | Leroy Merlin PT listings | High for the market; standard text unverified |
| Wallpaper trim allowance | 10 cm per strip | deutschland-rechner | Medium (sources say 5 to 10 cm) |
| Wallpaper straight match | Cut length rounded up to a multiple of the repeat | calculator consensus | Medium |
| Wallpaper offset match | Add half a repeat to each cut length | one calculator | Low; needs an authoritative source |
| Wallpaper openings | Do not deduct by default; optionally skip strips fully inside a door-height opening | Bob Vila; count-based US rules | Medium |
| Wallpaper reserve | +1 roll | German guides | Medium |
| Tile waste | Straight or brick 10%, diagonal 15%, herringbone 20% | Topps Tiles (brick), calculator consensus | Medium; no standards body |
| Tile complex-room surcharge | +5% | calculator sources | Low |
| Grout | (A+B)/(A×B) × thickness × joint × 1.6 kg/m², +10% | Mapei | Medium; formula text was garbled |
| Plank waste | Straight 10% (5% for simple rectangles), diagonal 15%, herringbone 20% | Egger support and blog; Topps Tiles | Medium |
| Plank pack size | User input; placeholder 1.99 m² | Egger | Medium |
| Skirting | Perimeter minus door widths, +10%, board length input with 2.4 m placeholder | calculator consensus | Medium to Low |
| Plan scale | 1:50, falling back to 1:100 | designingbuildings.co.uk, ISO 5455 | Medium |

## (b) Open questions

1. Does magicplan's Estimator deduct openings and apply a waste factor on its own? Needs help.magicplan.app or the app.
2. What is the authoritative offset (half-drop) wallpaper formula? EN 235 or a manufacturer guide (A.S. Création, Rasch, Graham & Brown) would settle it.
3. Is Dulux UK's "up to 13 m²/L" per coat or for the two-coat system?
4. What do Portuguese suppliers (Leroy Merlin PT, CIN, Robbialac, Revigrés) state for tile waste and skirting rules and lengths? Only Brazilian Portuguese sources were found.
5. What do Reddit and tradesperson forums actually say? None could be read.
6. How well does `ARWorldMap` relocalise in a furnished room days later, after furniture or lighting changes? Apple gives no numbers, so this needs a device test once runs are set up.
7. Should wallpaper and tile estimates be per wall rather than per room? A per-wall strip layout is more accurate and the scan data supports it, at the cost of more UI.
8. What does focalScan do for wallpaper repeat and tile waste by layout? Needs a hands-on install.
9. What exact formats do RoomScan Pro and CubiCasa export? Only secondary listings were found.
