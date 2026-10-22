## Private Pods / Secrets Setup

Some modules (FearlessKeys, SSFAssetManagmentStorage) live in a private CocoaPods spec. To run full builds/tests locally:

1. Generate a GitHub PAT with `repo` read access (the builder account already has one).
2. Run the helper script. It stores the token with your git credential helper (the login keychain on macOS), never in git config, and writes a local `.env.private` file:

   ```bash
   scripts/secrets/setup-private-pods.sh
   source .env.private   # enables INCLUDE_FEARLESS_KEYS=1 for pod install/dev-setup
   ```

   The script prompts for the token without echoing it. It also accepts the token in `GH_PAT_READ`, but that leaves it in your shell history if you type it on the command line.

3. Install pods and bootstrap SwiftPM as usual:

   ```bash
   pod install
   scripts/dev-setup.sh
   ```

4. If you also have the Google/OKX keys, drop the `google-keys.txt` payload into `Pods/FearlessKeys/FearlessKeys/Classes/` and export the required env vars (`GOOGLE_CLIENT_ID`, `OKX_API_KEY`, etc.) before running the app. The build reads `google-keys.txt` as `KEY=VALUE` data and takes only the Google sign-in settings from it; it never runs the file.

To remove the stored token later:

```bash
printf 'protocol=https\nhost=github.com\nusername=x-access-token\n\n' | git credential reject
```

Older versions of the helper wrote the token into `~/.gitconfig` as a `url."https://<token>@github.com/".insteadOf` rewrite. `scripts/ci/fix-git-url-rewrite.sh` removes such rewrites without printing the token.
