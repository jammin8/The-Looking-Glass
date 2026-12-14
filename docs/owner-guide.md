# Living with The Looking Glass

The portrait opens in the last room you chose. A single tap on the winter hall asks the lead dog to move toward that part of the floor. The dog may stay still for many minutes between walks.

## Oil painting at rest

After 15 quiet seconds the colors warm and fine brush marks emerge over six seconds. The dogs can keep breathing and blinking. A tap, a walk, a reaction to a visitor or a rare event brings the details back in under half a second. The setting is on by default. Use the switch on the last setup page to turn it off. With Reduce Motion, the finish changes without an animated transition.

## Owner controls

- Tap five times with two fingers within 3½ seconds to reopen setup.
- Double-tap with three fingers to open or close the quick controls. The time slider previews the light. Closing the panel returns the painting to the current time.
- Choose Auto for a handheld iPad. For a mounted frame, choose Portrait or Landscape. The painting can rotate inside the window if the window itself cannot turn.
- Choose Touch for operation without sensor permission. Knock adds the accelerometer. Mic and Camera each include knock detection and are mutually exclusive. Camera observations and microphone transients are processed on the iPad.
- The weather option sends rounded coordinates to Open-Meteo over Wi-Fi. Without a selected region the portrait uses an offline almanac. A live reading expires after three hours.
- Hearth and rain sounds start disabled. The overnight display setting controls dimming. On leaving the app the screen returns to its previous brightness.

## Bring your own companions

In setup, go to the last page and choose **Import companions for the winter hall**. Pick a local .lppkg file in Files. The lead dog takes the chaise. A second dog starts on the rug. With three dogs, the visitors take turns through the corridor. Other rooms retain their painted artwork. The special chaise cutout belongs to the built-in dog. Imported dogs use their own sprites there.

The iPad checks the archive and prepares the images before switching. A failed import leaves the current selection alone. The last good package is available for automatic recovery. **Restore built-in artwork** removes imported copies on this iPad, including the backup. Keep your original file.

### Preparing a file

Keep all photos, sprite folders and packages private. Each directory name is a unique companion ID of up to 64 ASCII letters, digits, hyphens or underscores, beginning with a letter or digit. Supply six 1024 × 1024 noninterlaced RGBA8 PNGs per dog. For a folder named willow, use willow_rest_loaf.png, willow_rest_loaf_blink.png, willow_sit_window.png and willow_walk_right_01.png through willow_walk_right_03.png. Keep the two loaf poses aligned, use a transparent background, and place the feet about 8% above the lower edge. Use a new output filename. Pass one to three directories in order.

```sh
python3 tools/art/build_companion_package.py ~/Portraits/hall.lppkg ~/Portraits/willow
swift run --package-path Packages/PortraitCore PortraitSimCLI --check-package ~/Portraits/hall.lppkg
```

The package uses a store-only ZIP with a 160 MiB limit and 8 MiB per image. It replaces companion art. The scene, lighting and events come from the app. The checker installs into a temporary folder, reopens the selection and removes the temporary copy.

## Checking unattended operation

Use quick controls to inspect the current run, longest previous duration, mean completed frames per second, maximum gap, peak sampled footprint and worst sampled thermal state. A pause, restart or gap over five seconds ends the current run. The app saves aggregate metrics with checkpoints. A crash can lose the latest checkpoint interval.

A duration marker alone does not establish acceptance. Review the framed iPad at dawn, dusk and night, check that the dog stays planted during a walk, and inspect the results after 72 continuous hours and again after seven days. A development install does not provide permanent distribution or supervised recovery after a reboot.
