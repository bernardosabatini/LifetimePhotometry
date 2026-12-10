# Notes for Claude: picking up FLIMIR_DataAcq on another machine

Written 2026-12-10 so a fresh session can continue without the old transcript.
Repo: `bernardosabatini/LifetimePhotometry`, branch `main`. MATLAB app (uifigure
GUI, `FLIMIR_DataAcq.m`) for FLIM-IR acquisition with a 4-phase homodyne mixer
and a phase shifter. No Python on the original machine.

## Layout
- `FLIMIR_DataAcq.m` - the GUI, one big function with nested functions. `app` is
  a struct of handles/state captured by those nested functions.
- `calibration.m` - phase shifter sweep (multiscale 1/3/10 s ramps, or averaged
  ten 1 s ramps) with a live monitor window. Takes `(app, mode, acquireFcn)`;
  passing `acquireFcn` is a dry run with no hardware.
- `calculate_phase_calibration.m` - fits the sweep, builds `mixerCalibration`
  (`phi_actual`, `max_VIF`, `min_VIF`, `meanVDC`, `tau_bar`, `omega`, ...).
- `calculate_tau_s_g.m` - per-block lifetime and phasor from a calibration.
- `dark_calibration.m` - channel offsets with the laser blocked.
- `FlimirDaq*.m` - device backends (NI, LabJack, Simulated).

## Done this session (all pushed)
1. **Calibration sample type** (`269642b`). Calibration panel on the Settings
   tab has a dropdown (`app.calibSampleDropdown`: `reflection` or
   `fluorescence`) and a lifetime spinner in ns (`app.calibTauSpinner`, default
   2.4, enabled only for fluorescence). `calibration.m` passes
   `tauBar = tauBarNs*1e-9` to `calculate_phase_calibration` (reflection = 0 =
   zero shift). Stored in settings JSON as `calibSample` / `calibTauNs`, and in
   the calibration record as `sampleKind` / `tauBarNs`. The fitting code already
   removed atan(omega*tau) from the shifter curve; it was just never given a
   value before.
2. **No valid calibration** (`3814faa`). `calibrationValid()` in the GUI: all
   required fields present and finite, `meanVDC ~= 0`, and the calibration's
   `invertIntensity` matches the checkbox. If not valid, a run still writes all
   raw data, plots intensity only, and leaves lifetime/phasor NaN. Run metadata
   now has `calibrationValid` and `darkCalibration` so a run can be calibrated
   post hoc from the saved file. Mode label, Setup dialog and settings summary
   say so.

## Not done / not verified
- Neither change has been run through a full simulated sweep or acquisition.
  Verified only that the GUI builds headlessly and the new controls and labels
  show correctly (screenshot via `exportapp`).
- Fluorescence path untested on a real sample. Check the sign: a reflection and
  a fluorescent sample of known tau should give the same lifetimes afterwards.
- There is no post hoc calibration tool yet. The metadata and raw file hold what
  it needs (`.bin` is interleaved doubles, channels fastest; layout in the
  `_metadata.mat`), but nothing reads them back and calibrates.

## Testing without hardware
MATLAB was at `C:\MATLAB\R2026a\bin\matlab.exe`; check the path on this machine.
Run `matlab -batch`.
- Startup calls `uigetfile`, which blocks in batch. Put a stub `uigetfile.m` on
  the path that returns `FLIMIR_default_settings.json` and the repo folder.
- Find the figure with `findall(groot,'Type','figure')`, call callbacks
  directly, `exportapp(fig,'x.png')` to check layout, and always
  `set(f,'CloseRequestFcn',''); delete(f)` before exiting.
- Simulated backend needs no DAQ.

## Working preferences
- Commit and push only when asked; commit messages end with the
  `Co-Authored-By` line from the session's attribution instructions.
- Git warns about LF -> CRLF on these files; harmless.
- Keep replies short and say plainly what was and was not verified.
