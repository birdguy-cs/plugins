# Plugins for Bird Guy's Soundboard

The soundboard's **Plugins → Get Plugins** page installs from this folder. None of these are
included with the soundboard itself.

| plugin | what it does | permissions |
|---|---|---|
| [Echo](plugins/echo.rhai) | room reverb and echo on soundboard sounds, your mic, or both, each with its own settings | none |
| [Mic EQ](plugins/mic_eq.rhai) | EQ, filters, compressor and voice effects for your mic | none |
| [Random Sound](plugins/random_sound.rhai) | a button that plays a random sound | none |
| [Waveshare ScreenKey](plugins/screenkey.rhai) | an SK18 ScreenKey as a sound pad | that USB device, wallpaper |
| [VR](plugins/vr.rhai) | a sound pad on your wrist (OpenXR / SteamVR) | VR |

To write your own, see [Writing plugins](docs/writing-plugins.md) and the
[function reference](docs/api.md).

## Changing or adding a plugin

1. Edit or add `plugins/<id>.rhai` (`id`: a-z, 0-9 and `_`), and raise its `VERSION`.
2. Run `python3 make_index.py`.
3. Commit the plugin and `index.json` together, and push to `main`.

The soundboard checks each download against the SHA-256 in `index.json`. GitHub caches files for
about five minutes, so right after a push an install can fail its check: try again shortly.

**Everything in `index.json` is trusted by the soundboard**: installing a plugin allows the
permissions it lists, without asking again. Review other people's changes with that in mind.
