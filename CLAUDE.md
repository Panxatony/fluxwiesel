# Fluxwiesel

The project instructions live in AGENTS.md so that every coding agent reads the same text:

@AGENTS.md

## Claude Code specifics

- Reply to the user in German; keep code and comments in English.
- The scratchpad directory of the session is the place for temporary images, flux captures and
  extracted files. Nothing of that kind belongs in the repository.
- To show a change working, build the app with `./Scripts/make-app.sh` and start
  `build/Fluxwiesel.app`; if the app is running, check with `lsof` that it is not using the
  serial port before restarting it.
