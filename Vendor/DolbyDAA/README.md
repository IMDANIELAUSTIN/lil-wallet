# Dolby Audio for Applications (DAA) SDK Drop-In Slot

Dolby distributes the **DAA SDK** (`v3.5.7+`) exclusively to approved Dolby licensees through the [Dolby Customer Portal](https://customer.dolby.com/).

Salt ships with the complete **DAAPlay** integration (`SaltDAADecoder`, `AC4FrameParser`, `DolbyAudioSystemManager`, `DolbyAC4AudioEngine`, and MP4 raw AC-4 frame extraction) pre-wired behind `SALT_HAS_DOLBY_DAA_SDK`.

## Activation Steps (Once Your Dolby Account Is Approved)

1. Download the official **Dolby Audio for Applications (Dolby AC-4)** iOS SDK from Dolby.
2. Copy the three files into this folder:
   - `Vendor/DolbyDAA/include/dlb_decode_api.h`
   - `Vendor/DolbyDAA/include/dlb_buffer.h`
   - `Vendor/DolbyDAA/lib/lib_daa_ac4dec_ios_generic_float32_release.a`
3. Run the activation script from the repository root:
   ```bash
   ./Scripts/setup-dolby-daa.sh
   ```
4. Build and run on a physical Apple Silicon iPhone or iPad (`iphoneos-arm64`).

> **Note:** Dolby's `lib_daa_ac4dec_ios_generic_float32_release.a` static archive is built for `iphoneos-arm64` only. `Configuration/SaltMedia.xcconfig` automatically links it on `iphoneos*` while keeping `iphonesimulator*` builds green.
