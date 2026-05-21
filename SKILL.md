---
name: ue-audio-extractor
description: Extract and convert music/audio from Unreal Engine game packages, especially .pak files containing UE4/UE5 streamed Bink Audio or UEBA assets (.uasset/.uexp/.ubulk). Use when the user asks to get music from an Unreal Engine game install, unpack game audio from Steam/Epic game folders, convert BINKA/UEBA assets to WAV, or gather all extracted game music into a playable folder.
---

# UE Audio Extractor

## Workflow

Use the bundled script first on Windows:

```powershell
powershell -ExecutionPolicy Bypass -File "<skill>/scripts/extract-ue-bink-audio.ps1" -InputPath "<game-folder-or-pak>" -OutputDir "<output-folder>" -Flatten
```

The script:

1. Finds `.pak` files when `-InputPath` is a game folder.
2. Uses bundled `assets/tools/repak/repak.exe` to unpack candidate audio folders.
3. Finds `.uexp + .ubulk` pairs with an `ABEU` UEBA header.
4. Builds temporary `.binka` files.
5. Uses bundled `assets/tools/vgmstream/vgmstream-cli.exe` to convert them to `.wav`.
6. Optionally copies all WAV files into a flat `wav-flat` folder when `-Flatten` is set.

## Defaults

The script extracts these common Unreal audio locations:

```text
Content/Audio/
Content/Sounds/Music/
Content/TheMusicBundle/
```

For `Content/Audio/`, it keeps likely music tracks by default:

```text
Chasing_The_Wind
DarkSuspensMusic
GameOverSound
HardRockMusic
HeavenMusic02
LobbyMusic
WarehouseMusic
```

For a different game, pass custom includes and disable the name filter if needed:

```powershell
powershell -ExecutionPolicy Bypass -File "<skill>/scripts/extract-ue-bink-audio.ps1" `
  -InputPath "<game-folder-or-pak>" `
  -OutputDir "<output-folder>" `
  -Include "Content/Audio/" "Content/Music/" "Content/Sound/" `
  -AudioNameRegex ".*" `
  -Flatten
```

## Output

Expect:

- `converted-music/` with the original asset folder structure and `.wav` files.
- `wav-flat/` with renamed WAV files when `-Flatten` is set.
- `_assets/` with extracted `.uasset/.uexp/.ubulk` files unless `-RemoveExtractedAssets` is set.
- `.binka` intermediate files only when `-KeepBinka` is set.

After running, report the WAV count, total size, and output folder. If `vgmstream-cli.exe -i` succeeds on a few `.binka` files, mention sample duration/sample rate as validation.

## Guardrails

Use only for locally installed games or user-provided packages. Keep the wording to personal backup/listening use and do not help upload, redistribute, or evade DRM. If `.pak` content is encrypted and no key is available, explain that extraction is blocked.

## Bundled Tools

- `assets/tools/repak/repak.exe`: unpacks Unreal `.pak` files, including Oodle-compressed entries.
- `assets/tools/vgmstream/vgmstream-cli.exe`: decodes Bink Audio/UEBA streams to WAV.
