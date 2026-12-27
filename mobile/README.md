# 3D Print for iOS and Android

Shows the printer's camera, status and AI verdict on the phone (Flutter). It connects to the [relay server](../relay/README.md) and can only watch, not control.

```bash
flutter run                  # on a connected phone
flutter build apk            # Android
flutter build ipa            # iOS, needs your signing team in Xcode
flutter test
```

To pair, open **Phone and AI watch** (Telefon ve yapay zeka takibi) in the … menu of the Mac app and scan the code. Turn the phone sideways for the camera alone, and pinch to zoom.

The Android release build is still signed with the debug key; add your own signing configuration in `android/app/build.gradle.kts` before publishing.
