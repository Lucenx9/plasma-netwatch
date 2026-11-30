# Publish a stable release

One tag identifies the widget, its Python daemon, and the optional collector.
GitHub hosts the signed NetWatch repositories for APT, DNF, and pacman. The KDE Store is an optional channel for the widget.

## Configure repository signing once

1. Create the GitHub environment `package-release`. Restrict deployment to release tags and the default branch.
2. Set its variable `PACKAGE_SIGNING_FINGERPRINT` to the uppercase fingerprint of the primary OpenPGP key.
3. Set its secret `PACKAGE_SIGNING_KEY` to an ASCII-armored export with a signing subkey that CI can use without interaction.
4. Keep the primary secret key offline. Publish the primary fingerprint through your normal release channel.

The publication job needs write access to the `packages-stable` branch.
GitHub serves that branch as static files. The project can publish without GitHub Pages or a distribution sponsor.

## Publish an update

1. Set the same numeric version in `metadata.json`, `collector/Cargo.toml`, and `collector/arch/PKGBUILD`. Update the Cargo lockfile.
2. Run `python3 collector/bundle-sources.py`. Commit the updated bundle with the version change.
3. Tag the tested commit as `vMAJOR.MINOR.PATCH`. Push the tag.
4. Review the draft GitHub Release after CI completes. Check the version, the release notes, and the package files.
5. Publish the stable release. The workflow signs the native repositories and publishes them in one commit.
6. Check the release notes for the primary fingerprint and setup checksums. The workflow adds these after publication.

For optional KDE Store distribution, upload the tested `.plasmoid` to the same Store entry. Set the Store version to match the tag.

For a prerelease, keep the files outside the stable repositories and Store entry.
To retry publication, run **Publish the stable NetWatch repositories** from `main`. Select the published tag.
Use a new version if a published package needs a correction. Existing clients can still fetch older packages by filename.

## Check compatibility

CI installs the widget over the previous package in an isolated Plasma profile.
CI also tests package upgrades from signed test repositories on Ubuntu, Fedora, and Arch. The test uses an enabled account and a disabled account.
It checks the old client with the new collector and the new client with the old collector.
When you change the compatibility baseline, update the pinned checkouts and version assertions in CI.
