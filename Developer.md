# Development

Read the [AI policy](AIPolicy.md) before contributing.

## Building

You need Xcode 27, Ruby, and Python 3.

Bootstrap uses the full Xcode installation selected by `xcode-select`, with
`/Applications/Xcode.app` as a fallback. To choose a specific installation or
run the test scripts with Xcode installed elsewhere, set `DEVELOPER_DIR`:

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.2.0.app/Contents/Developer
```

```sh
./bootstrap.sh
open DGSPhone.xcworkspace
```

Select **DGS Debug**, choose an iPhone simulator, and run. For a physical phone,
select your own development team and adjust signing and bundle IDs as needed.

Bootstrap installs CocoaPods dependencies and builds Fuego from verified upstream
sources. Everything stays in `.tools`, `Pods`, and `.build`; no sudo is needed.
Run bootstrap again if you remove dependencies or build products.

## Testing

After bootstrap:

```sh
python3 scripts/test-push-registration.py
python3 scripts/test-server-trust.py
```

These check registration callbacks and certificate handling locally. Test changed
behavior in the app too. Real push delivery needs a device, configured push service,
and APNs credentials; simulator notifications do not verify delivery.

## App Store screenshots

Build **DGS Debug** for a dedicated simulator. Boot a 13-inch iPad Pro in
portrait and pass its UUID and the built app to the capture script:

```sh
python3 scripts/capture-store-screenshots.py --ipad-13 SIMULATOR_UUID /path/to/DGS.app
```

The script switches the simulator to Dark Mode, sets the status bar to 9:41,
and saves three JPEGs to `.build/store-screenshots/ipad-13`. For iPhone, run
the same command without `--ipad-13` on a dedicated iPhone simulator. The
iPhone run also exports the board artwork.

`Classes/Screenshots/DGSStoreScreenshots.m` holds the offline sample games and
scene behavior. It is compiled only for Debug simulator builds. The script
chooses the scene and supplies the historical SGF position as launch
environment variables. Launching normally uses the usual login and game list.

## Push backend

Push notifications use a new, separately maintained backend whose source is
currently private. Its source and service credentials are not needed to build
the client or run the checks above.

`Config.h` selects the push service. Debug uses development APNs; Release uses the
production service. Use test accounts for development and keep credentials out of Git.

## Privacy policy

The login footer opens `DGSPrivacyPolicyURL` from `DGSPhone-Info.plist` in the
in-app Safari browser. It sits directly below Acknowledgements & Licenses.
Both links use Dynamic Type.

The policy text is kept in `docs/privacy-policy.md`. Its intended public address
is `https://dragongoclient.net/#privacy`, a separate section of the Carrd site.
Keep the public policy and this copy in sync when data handling changes, and
verify that the section is published before shipping a build that links to it.
