# Logitech C910 Control for macOS

A macOS app that changes image settings on the Logitech HD Pro Webcam C910 (USB ID `046d:0821`). It sends USB Video Class requests to the camera. Video apps continue to select the C910 through macOS’s built-in capture driver.

## Build and open

The app requires macOS 15 or later. Building requires Xcode or the Command Line Tools with the macOS 15 SDK or newer.
Build with the macOS 26 SDK or newer to get native Liquid Glass styling on supported macOS versions.

```sh
./scripts/build-app.sh
open 'build/Logitech C910 Control.app'
```

## Disk images

Use the DMG for your Mac’s processor. Open the disk image and drag the app to Applications.

| Mac | Disk image |
| --- | --- |
| Apple Silicon | `Logitech-C910-Control-arm64.dmg` |
| Intel | `Logitech-C910-Control-x86_64.dmg` |

GitHub Actions builds both images on macOS 26 with Xcode 26.6 and uploads them as separate build artifacts. Both images contain an app that supports macOS 15 or later. Pushing a version tag such as `v0.1.0` publishes both images on the same GitHub release. The app in each image is ad hoc signed. The images are distributed without Apple notarization.

To package the images locally, run the following commands. The results are written to `build/distribution/`.

```sh
./scripts/package-dmg.sh arm64
./scripts/package-dmg.sh x86_64
```

## Use

Connect the C910 and open the app. The controls reflect the settings the camera reports. Use **Refresh** after reconnecting the camera or changing a setting in another app.

- Choose **Start Preview** and allow camera access when macOS asks. Use the **720p** and **1080p** buttons to switch the preview resolution.
- Turn off autofocus or auto white balance to make the corresponding manual adjustment. Select manual exposure to set exposure time.
- Adjust gain, brightness, contrast, saturation, sharpness, backlight compensation, and anti-flicker.
- In **Focus & Framing**, use the **Zoom Level** stepper to set hardware zoom. The preview briefly pauses and resumes automatically because the C910 applies zoom between capture sessions. Stop video in any other app using the camera before changing zoom. The C910 can limit zoom at 1080p, so use the 720p preview to check framing. Pan and tilt move the digital crop when zoomed in.
- RightLight appears when the camera exposes the Logitech control. The image effect can depend on the scene and exposure mode.

The app reads current settings on launch. Adjustments apply to the physical camera, so other apps can see them. The camera or another capture app may reset settings when the stream restarts or the camera reconnects.
