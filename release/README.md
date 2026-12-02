# Publish a stable release

One tag identifies the widget, its Python daemon, and the optional collector.
The GitHub Release supplies the per-user widget and its collector packages. The KDE Store and native repositories are optional channels.

## Configure release signing once

1. Create the GitHub environment `package-release`. Restrict deployment to release tags and the default branch.
2. Set its variable `PACKAGE_SIGNING_FINGERPRINT` to the uppercase fingerprint of the primary OpenPGP key.
3. Set its secret `PACKAGE_SIGNING_KEY` to an ASCII-armored export with a signing subkey that CI can use without interaction.
4. Keep the primary secret key offline. Publish the primary fingerprint through your normal release channel.

The widget takes its initial verification key from the GitHub Release that the user installs.
For later updates, the installed widget checks the new archive against that key. Keep the same primary fingerprint when renewing signing subkeys.
Installations need a new trusted key export before they can check a signature from a new subkey.
For a key change, sign a transition release with the old signing key. Include the new verification key in that release.
For a GitHub Actions transition, set `PACKAGE_SIGNING_FINGERPRINT` to the new primary fingerprint.
If the primary key changes, set `PACKAGE_ARCHIVE_SIGNING_FINGERPRINT` to the old primary fingerprint.
If you replace only a signing subkey, keep the same primary fingerprint in `PACKAGE_SIGNING_FINGERPRINT`.
Set `PACKAGE_ARCHIVE_SIGNING_FINGERPRINT` to the old signing subkey's uppercase fingerprint.
The release scripts select that exact subkey. Keep the old subkey valid until you publish the transition.
Import both signing subkeys through `PACKAGE_SIGNING_KEY`.
After the transition, remove `PACKAGE_ARCHIVE_SIGNING_FINGERPRINT` and the old signing subkey from the environment.

To build the archive locally, run `release/sign-widget vMAJOR.MINOR.PATCH NEW_FINGERPRINT ASSET_DIRECTORY OLD_FINGERPRINT`.
The fourth argument selects the archive signer. The second selects the embedded verification key and the collector manifest signer.
For a subkey replacement, use the old signing subkey's fingerprint as the fourth argument.
Omit the fourth argument for ordinary releases.
In the transition release notes, publish both signing fingerprints and link to the preceding stable release for manual verification.
Follow the [installation guide](install.md) to verify the transition archive with the previous key.
Users who miss the transition must install the new trusted archive manually.

If you publish the native repositories, publish the transition tag with both keys still configured.
The APT index uses the old signer for that tag. The new `netwatch-archive` package contains both public keys.
Leave the transition index available while existing APT systems upgrade `netwatch-archive`.
The next tag uses the new signer. After a primary-key change, it ships only the new primary key and its subkeys.
For Fedora and Arch, announce the new fingerprint before publishing. Users must enroll the new key using the [native installation guide](install.md#optional-system-packages).

## Publish an update

1. Set the same numeric version in `metadata.json`, `collector/Cargo.toml`, and `collector/arch/PKGBUILD`. Update the Cargo lockfile.
2. Run `python3 collector/bundle-sources.py`. Commit the updated bundle with the version change.
3. Tag the tested commit as `vMAJOR.MINOR.PATCH`. Push the tag.
4. Review the draft GitHub Release after CI completes. Check the version, the release notes, and the package files.
5. Check the direct-download `.plasmoid`, its `.sig`, and the exported `netwatch-release.gpg` key. Include the primary fingerprint in the release notes. The widget contains the signed collector manifest and five native packages.
6. Publish the release as the latest stable version. Running GitHub widgets check it on their next daily update.

For KDE Store distribution, upload the `.plasmoid` from the **netwatch-widget** CI artifact to the existing Store entry.
This artifact leaves updates to Discover. Set the Store version to match the tag.
Use the [NetWatch icon](../plasmoid/package/contents/screenshot.png) for the Store listing. This image also appears in Plasma's widget picker.

For a prerelease, keep the files outside the stable repositories and Store entry.
To publish optional native repositories, run **Publish the stable NetWatch repositories** from `main`. Select the published tag.
This job needs write access to the `packages-stable` branch. It adds enrollment checksums to the release notes.
Use a new version if a published package needs a correction. Existing clients can still fetch older packages by filename.

## Check compatibility

CI installs the widget over the previous package in an isolated Plasma profile. It checks the automatic update with a disposable signing key.
It also checks a damaged signature, the pause setting, concurrent checks, and collector authorization.
CI also tests package upgrades from signed test repositories on Ubuntu, Fedora, and Arch. The test uses an enabled account and a disabled account.
It checks the old client with the new collector and the new client with the old collector.
When you change the compatibility baseline, update the pinned checkouts and version assertions in CI.
