# Sketto development workflow

1. Implement the change on a branch and run the relevant tests.
2. Run `make try-app` on the Mac. Verify that Sketto Preview opens and give the user a short list of things to try. Leave the installed version and its settings intact.
3. **Wait for the user's explicit OK after they try the preview before opening a pull request.** If they request changes, update the build and repeat the local check. Passing tests alone do not count as user approval.
4. Open a pull request for the approved changes. Merge only after checks pass and the user has authorized the merge.
5. Publish the release from the merged revision and verify the downloadable artifacts and checksums.
6. Update the Homebrew formula and cask in `hiroki23/homebrew-tap` for that release. After the tap update is merged, upgrade the existing Homebrew installation on the Mac and verify the installed version and app launch.

Respect the scope of the user's approval for merging, publishing, and upgrading. If the user has already authorized the full sequence, continue without asking again at each step.
