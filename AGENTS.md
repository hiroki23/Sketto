# Sketto development workflow

1. Implement the change on a branch and run the relevant tests.
2. Run `make try-app` on the Mac. Verify that Sketto Preview opens and give the user a short list of things to try. Leave the installed version and its settings intact.
3. **Wait for the user's explicit OK after they try the preview before opening a pull request.** If they request changes, update the build and repeat the local check. Passing tests alone do not count as user approval.
4. Open a pull request for the approved changes. Merge only after checks pass and the user has authorized the merge.
5. Build the release from the merged revision with `make release-dmg`. It must use the certificate recorded in `Scripts/ReleaseCertificate.txt`, since another certificate would reset screen recording permission for everyone. The user creates it once, before the first release after 0.2.1, with `sh Scripts/SigningIdentity.sh release <backup.p12>`. Increase `CFBundleVersion` for every release.
6. Publish `Sketto.dmg`, the `Sketto-<version>-arm64.zip` update archive and `SHA256SUMS`. Keep these names: the download page links to `Sketto.dmg` in the latest release, and installed copies look for the archive. Verify the downloads, then update the installed copy from inside the app and check the version, launch and screen capture. Copies up to 0.2.1 can’t update themselves, so install the first release after it from the disk image instead.
7. If `Site/` changed, run the **Publish site** workflow after the release and check the live download button.

Sketto is distributed from its download page and GitHub releases, not Homebrew.

Respect the scope of the user's approval for merging, publishing, and upgrading. If the user has already authorized the full sequence, continue without asking again at each step.
