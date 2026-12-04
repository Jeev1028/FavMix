# FavMix

iPhone app (iOS 17+, SwiftUI) that plays Apple Music favorites and local MP3/M4A/WAV/FLAC files in one queue.
Unsigned IPA built by GitHub Actions.

## Install / update with SideStore (or AltStore)

Add this source (SideStore ▸ Sources ▸ +):

```
https://github.com/Jeev1028/FavMix/releases/download/latest/apps.json
```

Every push to `main` rebuilds and republishes it, so SideStore shows updates automatically.
Direct IPA: https://github.com/Jeev1028/FavMix/releases/download/latest/App.ipa

## Limits
- Apple Music DRM tracks only play through Apple's player (MPMusicPlayerController); local files use AVPlayer.
- iOS may not expose the "Favorite Songs" playlist; the app says which source it used and falls back to 4★+ ratings (Settings).
