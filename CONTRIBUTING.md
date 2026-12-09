# Contributing to network-test-cli

Thank you for helping. Bug reports, fixes and new checks are all welcome.

## Reporting a problem

Open an issue with:

- what you ran (the command line, including any options);
- the output, ideally from `--no-color` or `--json` (replace your IP address if you prefer);
- your system: `uname -a`, `bash --version` and `curl --version`.

If one check gives a strange number, say what you expected and why. Network results differ from place to place, so the output itself helps most.

## Making a change

The whole tool is one file, `velonet.sh`. Keep it that way: people read it before they pipe it into bash.

Rules for every change:

1. **bash 3.2 or newer.** macOS still ships bash 3.2, and the one-liner runs with it. No associative arrays, `mapfile`, `${var,,}`, `$EPOCHREALTIME` or `printf '%(...)T'`. Do not expand an empty array under `set -u`.
2. **No root, nothing installed, nothing saved.** Only `curl` is required. Other tools (`dig`, `drill`, `ping`) are optional: when one is missing, say so in plain words and carry on.
3. **Honest output.** A value that could not be measured is shown as such (`null` in JSON), never guessed or filled in.
4. **Fast.** The default run takes about 5 seconds. Run network waits in the background, and give every request a timeout.
5. **Plain, calm wording.** Explain what a result means and what to do, without alarm.
6. **Contacts only the hosts the README lists.** A new endpoint needs a reason, a line in the README's privacy section, and must be a stable, public service.

## Testing

Before opening a pull request, run:

```sh
shellcheck velonet.sh tests/smoke.sh
bash -n velonet.sh
bash tests/smoke.sh
```

The smoke test needs `python3` and a network connection. To check bash 3.2 without a Mac:

```sh
docker run --rm -v "$PWD:/v:ro" bash:3.2 sh -c 'apk add -q curl python3 && cd /v && bash tests/smoke.sh'
```

CI runs ShellCheck and `bash -n`, then the smoke test on Ubuntu and on macOS with `/bin/bash` (3.2).

To try the script against another server that answers `/ip` and `/ip/country` the same way, set `VELONET_SITE`, for example `VELONET_SITE=http://localhost:3000 ./velonet.sh`.

## Releasing

1. Bump `VERSION` in `velonet.sh` and add a section to `CHANGELOG.md`.
2. Tag the commit (`v1.2.0`) and create a GitHub release.
3. The copy served at `https://velordp.cloud/net.sh` is updated by VeloRDP from the tagged file.

## License

By contributing you agree that your work is released under the [MIT License](LICENSE).
