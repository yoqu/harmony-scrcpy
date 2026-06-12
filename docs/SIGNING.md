# Signing the device app (one-time)

The connected phone is a **closed HarmonyOS NEXT** device — it only installs apps
signed through **Huawei AppGallery Connect**. You have **DevEco Studio 6.1**
installed, so the easiest route is its built-in *automatic signing*. This is a
one-time, ~2-minute interactive step (it needs your Huawei account login, which
can't be scripted). Afterwards everything is one command.

## Option A — DevEco automatic signing (recommended)

1. Open **DevEco-Studio.app**.
2. **File ▸ Open…** and choose this repo's `device/` folder.
   - Let it finish "Sync" / `ohpm install` (it uses the same SDK 6.1.1).
3. Sign in: top-right account icon ▸ **Sign In**, log in with your Huawei
   developer account.
4. Keep the phone **plugged in and unlocked**.
5. **DevEco-Studio ▸ Settings ▸ (Project) Signing Configs** *(or* File ▸ Project
   Structure ▸ Signing Configs*)*:
   - Tick **Automatically generate signature**.
   - Click **Sign In / Apply**. DevEco registers this device's UDID and generates
     the keystore + certificate + provisioning profile, writing a `signingConfigs`
     block into `device/build-profile.json5`.
6. Back in a terminal, from the repo root:

   ```bash
   bash scripts/install_and_run.sh     # builds a SIGNED hap, installs, launches, forwards port
   bash scripts/run_mac.sh             # launches the macOS app
   ```
   On the phone, tap **Start Mirroring** and **allow** the screen-capture prompt.

> After step 5, `device/build-profile.json5` will contain real signing paths.
> That file may include machine-specific paths — it's fine to keep locally; don't
> commit secrets.

## Option B — Provide raw signing files

If you already have the material outside DevEco, copy
`scripts/signing.env.template` to `signing/signing.env`, fill in the paths and
passwords, then run `scripts/install_and_run.sh` (it signs with
`hap-sign-tool.jar`).

## Verifying

```bash
bash scripts/doctor.sh        # shows whether the app is installed and signing is configured
```

## Without signing

Everything still works in **screenshot mode** (live view ~2 fps + full control).
Just run `scripts/run_mac.sh` and leave the mode on **Auto** or **Screenshot**.
