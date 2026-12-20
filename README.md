# Glyphscape

Glyphscape draws colored ASCII behind Finder’s desktop icons. Click the terminal icon in the macOS menu bar to change the wallpaper. The prompt stays hidden until you open it.

## Setup

Use macOS 14 or later and Swift 6 from Xcode 16 or newer, or the matching Command Line Tools. Run these commands from the Glyphscape folder. The Swift package uses system frameworks and has no third-party dependencies.

### Run independently of Terminal

Run `./run.command` once. It builds a locally signed `Glyphscape.app` in this folder and asks macOS to open it. Once the shell prompt returns, you can close Terminal. You can also double-click the built app in Finder. To stop it, click the menu bar icon and choose **Quit**.

For automatic startup, enable **Start at Login** in the popover. Approve it in System Settings if macOS asks. Keep the app at that location. Uncheck the box to disable automatic startup. Quitting stops the current session and leaves the login preference unchanged.

Finder and login launches typically lack the shell’s `OPENAI_API_KEY`. Glyphscape starts with Ocean and works offline without a key. To use your exported key, quit any running copy and launch from the configured terminal. You can then close that terminal. The app does not store the key in the bundle or login item.

Quit before changing startup flags or rebuilding a running copy. Use `./run.command --build-app` to build only, or `./run.command --foreground` to keep the app attached to Terminal for debugging. The probe, preview and help commands always run in the foreground.

### 1. Check the desktop layer

```sh
./run.command --probe
```

Run this in a terminal in your logged-in macOS desktop session with part of the desktop visible. For about five seconds, a teal ASCII strip moves against a dark background. If a Finder desktop icon is visible, it should stay clickable above the animation. The probe reports the registered window levels, compares Finder’s layer when WindowServer exposes it, and checks that more than one animation phase was drawn. It exits automatically.

### 2. Try scene switching offline

```sh
./run.command --offline
```

The ocean scene opens with an aerial view of surf washing over sand. Click the Glyphscape menu bar icon and open **Gallery → Featured** for six animated previews. Choose a tile to switch immediately and close the gallery. You can also type a title and press Return or click **Apply**.

| Featured scene | Motion |
| --- | --- |
| Ocean | Aerial surf over sand |
| Palm Sunset | Silhouetted palms and rippling reflections |
| Rose Forest | Swaying foliage and drifting petals |
| Aurora Cabin | Snow falling over a mountain cabin |
| Glowing Candle | Flickering firelight |
| Moonlit Ocean | Waves beneath a starry sky |

**Style** starts on **Original**. Try **Ghibli** for hand-painted scenery with lush greens and warm, dappled light, **Signature** for turquoise edges and golden highlights, or **Synthwave** for violet and magenta. The other choices are Bioluminescent, Dark Fantasy, Surrealism, Ukiyo-e, Low Poly, Chiaroscuro, Ethereal Fantasy, Retro Pixel Art and Cosmic Minimalism.

Changing Style updates Featured previews locally. For a built-in scene the style changes its palette and preserves the composition and motion. For a custom prompt the style directs the model when you press **Apply**. Browsing styles and choosing a gallery tile never send a request.

The prompt accepts up to 500 characters, including spaces. The counter updates while typing and pastes are trimmed to fit. Click outside the popover to dismiss it. The wallpaper keeps running. Use **Quit** in the popover to stop.

### Import a photo

Choose a **Style** first or keep **Original** for the photo’s colors. Click **Import Image…** and select a JPEG, PNG or HEIC still image. In offline or procedural mode the photo goes straight to colored ASCII on your Mac.

In **Image API** mode, choose **Use Original** for local conversion or enter a change such as “Turn the streetlights on and add reflections on the wet pavement” and click **Edit with OpenAI**. Only that button sends a resized copy and your prompt (up to 500 characters) to the [Image edits API](https://developers.openai.com/api/reference/resources/images/methods/edit) for one billable request. Glyphscape converts the returned picture to ASCII with your selected palette. The original file is unchanged. See the key setup below to enable edits.

Photos open in **Still**. For movement that needs new poses, choose **Loop**. Optionally describe one repeating action, for example “A bird slowly beats its wings while hovering in place.” Confirm **Generate Loop** for one billable [OpenAI image edit](https://developers.openai.com/api/docs/guides/image-generation). Glyphscape sends a 16:9 center crop tiled into a 4 × 4 reference sheet and the optional instruction. The configured image model must support 2048 × 1152 JPEG edits. No video service or second API key is needed.

Glyphscape reads 16 poses in row order, blends neighboring frames and converts them into a five-second ASCII loop. The last pose blends back into the first. Generated poses can drift or overlap, and the model may misalign the grid. A nearly unchanged sheet triggers an error. A request can still incur a charge if its result is unusable or you switch away while it runs. Glyphscape never retries a generation automatically.

**Still** restores the original picture. Select **Loop** again for local replay. **Save** includes the generated sheet in the gallery for offline playback. **Remake…** asks before generating another sheet. Editing the picture creates a new still.

For local effects applied to existing details, choose **Motion → Analyze with OpenAI** to send a copy of the current picture and optional motion instructions for one billable analysis. Glyphscape uses the [Responses API](https://developers.openai.com/api/docs/guides/images-vision) with `store: false` and [GPT-4.1 mini](https://developers.openai.com/api/docs/models/gpt-4.1-mini). Set `OPENAI_MOTION_MODEL` to choose a different vision model with Structured Outputs. The request excludes the filename and edit prompt.

The model outlines moving areas and chooses direction, speed and strength to suit the picture. Glide moves a flying or floating subject within the frame. Undulate adds a traveling wave along a flexible body. These effects move existing details and cannot reconstruct hidden parts or generate new poses. Glyphscape also renders ripples, breaking surf, swaying foliage, fluttering blossoms, flames, drifting clouds and pulsing light locally. Boundaries are approximate. If no suitable subject is found the picture stays still. **Use Ambient Motion** adds drifting light and particles locally without sending anything.

The status shows the selected effects. Choose **Reanalyze…** to request a fresh billable analysis with optional guidance, such as “Prioritize the flying subject and move clouds in the opposite direction.” Switch between **Still** and **Motion** to reuse a successful analysis. **Save** keeps the picture, palette, motion regions and playback mode in **Gallery → Saved** for offline replay. Reimporting the file starts a new wallpaper. With **Edit Photo** checked, enter a change and press **Apply** or Return. Confirm **Edit with OpenAI** for one billable edit. The new picture opens in Still because its subjects may have moved. Uncheck **Edit Photo** to request a separate scene.

When launched normally without a key, Glyphscape offers a secure key field when you apply a custom scene prompt or request an AI photo feature. The key is shared across both features in memory until you quit or a request fails. Each custom prompt generates a billable image. With **Edit Photo** off, the app sends only the prompt and style instructions. Explicit `--offline` and `--procedural` launches disable new photo requests and retain local playback.

Use a single image up to 64 MiB and 64 megapixels, with each dimension between 32 and 16,384 pixels. Images are oriented, reduced to at most 720 pixels on the longer side and center-cropped to fit each screen.

For a text preview, run `./run.command --preview forest`. The other choices are `ocean`, `moonlit`, and `candle`.

### 3. Generate scenes with OpenAI

Create an OpenAI API key for a project with API access. In macOS’s default zsh, run the following and enter the key when prompted. Input is hidden and the key stays in the terminal session’s environment. [OpenAI API quickstart](https://developers.openai.com/api/docs/quickstart)

```zsh
read -rs 'OPENAI_API_KEY?OpenAI API key: '
export OPENAI_API_KEY
printf '\n'
./run.command
```

With a key, submit **a forest full of rose flowers** for a fresh illustration. Glyphscape sends the description and composition instructions to the Image API. One custom submission requests one billable 1536 × 960 medium-quality JPEG using `gpt-image-2.6-flare`. Set `OPENAI_IMAGE_MODEL` to use a compatible image model available to your project. [Image API reference](https://developers.openai.com/api/reference/resources/images/methods/generate), [Flare model and pricing](https://developers.openai.com/api/docs/models/gpt-image-2.6-flare)

The six Featured titles always play locally. **surf** and **beach** also select Ocean, and **candle** selects Glowing Candle. With `--offline`, Glyphscape matches keywords to the six presets. For example, **a beach with palm trees** plays Palm Sunset offline and requests a new image online.

For the original JSON scene generator, run `./run.command --procedural` with your API key. This mode uses `gpt-6.1-terra` for custom prompts. Set `OPENAI_MODEL` to select another Responses API model that supports Structured Outputs. [Structured Outputs](https://developers.openai.com/api/docs/guides/structured-outputs)

Submitting a changed description or style for a custom scene starts a new request. Repeating the same prompt and style with different whitespace is skipped. The wallpaper keeps moving during generation and after a failed request. Submitting another prompt or selecting a gallery tile cancels the previous request. A late result cannot replace your selection.

### 4. Keep a favorite

Click **Save** after generating a custom scene or importing a photo. **Gallery → Saved** shows your picks, newest first, six per page. Select one to replay it offline, even after restarting Glyphscape. Saved scenes restore their original prompt, style, source artwork or procedural layers, and local animation. To request a new interpretation, select the saved scene, change Style and press **Apply** with an API key.

Glyphscape writes one file per saved wallpaper under `~/Library/Application Support/Glyphscape/Gallery/`. Only scenes you explicitly save are kept there. The files contain the prompt and scene data, so treat them as personal files.

## Implementation

| Component | Responsibility |
| --- | --- |
| `PromptController` | Validates and deduplicates submissions. Cancels superseded requests. |
| `WallpaperStyle` | Supplies art direction for custom prompts and palettes for built-in scenes. |
| `GalleryPick`, `Gallery` and `GalleryView` | Define the featured collection, store selected scenes locally and display animated previews. |
| `HybridSceneGenerator` | Routes preset names locally and sends custom prompts to the selected generator. |
| `OpenAIImageGenerator` and `Artwork` | Request a single image, validate the response, and prepare a bounded color and motion map. |
| `ArtworkRenderer` and `ArtworkMotion` | Sample the artwork, choose colored glyphs and animate the scene locally. |
| `Scene` and `Renderer` | Select the artwork renderer or interpret validated procedural layers. |
| `DesktopHost`, `WallpaperView`, and `PromptBar` | Host the windows, draw ASCII with Core Text, and provide native prompt input. |

The artwork renderer adjusts exposure, sharpens edges, and converts the image to a colored ASCII grid cropped to each display. For prompt-generated images it estimates depth and motion regions from position, color, and contrast. English prompt keywords select effects such as wind, petals, ripples, firelight, rain and snow. Other subjects get moving light and drifting particles. These estimates can move similarly colored objects together. Gallery previews use the same renderer at up to 12 frames per second and stop when the gallery closes.

Procedural scenes contain a background color and up to eight layers. Each layer describes a glow, disc, bar, flame, wave field, particle field, ridge, or shoreline (`surf`) with normalized position, size, color, density, speed, and a printable ASCII ramp.

Artwork uses up to 400 × 180 cells on both standard and Retina displays. On a standard 1920 × 1080 monitor, Glyphscape fits 384 × 120 cells to the pixel grid. Procedural scenes use up to 300 × 144 cells. Core Animation scales a soft light map behind the glyphs. Each display targets up to 60 frames per second, subject to hardware, display refresh, and system load. The renderer accepts data only and computes every frame locally.

`swift test` covers image decoding and orientation, animation, rendering limits, input validation, both API payloads, style selection, preset routing, duplicate submissions, superseded results, gallery paging and saved scene playback.

### Bundled artwork

The built-in image generation tool created [PalmSunset.png](Sources/GlyphscapeCore/Resources/PalmSunset.png) with this prompt.

> Wide 16:10 full-bleed landscape illustration of a beach with palm trees at sunset in a luminous retro synthwave style. Two curved near-black palm silhouettes with broad, clearly separated fronds lean in from the left over a glistening violet sea. A large coral sun hangs low slightly right of center, reflected in a broken path of hot tangerine ripples. Indigo headlands, magenta cloud streaks, a strip of midnight sand. Bold shapes, rich gradients, crisp edges and a strong silhouette that reads at thumbnail size. No text, graphics, frames or people.

The same tool created [AuroraCabin.png](Sources/GlyphscapeCore/Resources/AuroraCabin.png) with this prompt.

> Wide 16:10 landscape wallpaper in a luminous ethereal woodblock illustration style. A dark timber cabin with a steep snowy roof and bright amber windows nestles among snow-laden fir silhouettes beneath tall jagged blue mountains. A flowing emerald and turquoise aurora arcs through a night sky. Deep ink navy shadows, crisp white snow banks, one winding trail of golden light. Cabin clearly recognizable at thumbnail size, near the lower center, mountains and trees layered in depth. Bold simple shapes and dramatic lighting. Full bleed, no people, no text, no borders.

The built-in image generation tool created [RoseForest.png](Sources/GlyphscapeCore/Resources/RoseForest.png) with this prompt.

> Wide 16:10 cinematic wallpaper illustration of a forest full of rose flowers. A winding ribbon of golden light on a forest path leads to a luminous misty clearing between towering dark teal tree trunks. Crimson and coral roses climb through the foliage on both sides. Several large foreground roses with clear spiral petals and bright pink rim light, broad emerald leaves, smaller blooms receding into the distance. Angled sunbeams, deep indigo shadows, rich jewel tones. Bold painterly silhouettes and strong value separation that read beautifully at thumbnail size. Full bleed, no lettering, no borders.

## macOS limitations

Glyphscape uses one click-through AppKit window per display, positioned above the system wallpaper layer and below the desktop icon layer. The prompt opens in a transient menu bar popover. Exiting closes the windows and reveals the system wallpaper. [Core Graphics window levels](https://developer.apple.com/documentation/coregraphics/cgwindowlevelkey), [AppKit window behavior](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct)

Run it in a logged-in graphical session. The wallpaper targets regular desktop Spaces. Full-screen apps, Stage Manager, and Show Desktop can affect when the windows are visible. Windows support is outside this prototype.
