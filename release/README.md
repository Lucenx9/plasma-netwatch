# Publish a stable release

One tag identifies the widget, its Python daemon, and the optional collector.
The KDE Store distributes the widget. The NetWatch project maintains the APT repository for Ubuntu and Kubuntu.

## Configure APT signing once

1. Create the GitHub environment `apt-release`. Restrict deployment to release tags and the default branch.
2. Set its variable `APT_SIGNING_FINGERPRINT` to the uppercase fingerprint of the primary OpenPGP key.
3. Set its secret `APT_SIGNING_KEY` to an ASCII-armored export with a signing subkey that CI can use without interaction.
4. Keep the primary secret key offline. Publish the primary fingerprint through your normal release channel.

The publication job needs write access to the `apt-stable` branch.
GitHub serves that branch as static files. The project can publish without GitHub Pages or a distribution sponsor.

## Publish an update

1. Set the same numeric version in `metadata.json`, `collector/Cargo.toml`, and `collector/arch/PKGBUILD`. Update the Cargo lockfile.
2. Run `python3 collector/bundle-sources.py`. Commit the updated bundle with the version change.
3. Tag the tested commit as `vMAJOR.MINOR.PATCH`. Push the tag.
4. Review the draft GitHub Release after CI completes. Check the version, the release notes, and the package files.
5. Publish the stable release. The APT workflow signs the indexes and publishes both architectures in one commit.
6. Copy the SHA-256 checksum for `netwatch-archive.deb` from the publication job summary into the release notes. Include the primary fingerprint.
7. Upload the exact `.plasmoid` from this release to the same KDE Store entry. Set the Store version to match the tag.

For a prerelease, keep the files outside the stable APT repository and Store entry.
To retry APT publication, run **Publish the stable APT repository** from `main`. Select the published tag.
Use a new version if a published package needs a correction. Existing clients can still fetch older packages by filename.

## Check compatibility

CI installs the widget over the previous package in an isolated Plasma profile.
CI also upgrades a local collector through a signed test repository. The test uses an enabled account and a disabled account.
It checks the old client with the new collector and the new client with the old collector.
When you change the compatibility baseline, update the two pinned checkouts in the CI workflow.
