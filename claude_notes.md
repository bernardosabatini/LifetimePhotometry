# Notes for Claude: picking up FLIMIR_DataAcq on another machine

Written 2026-12-10 so a fresh session can work without reading all ~8,700 lines
or the old transcript. README.md has the user-facing overview (requirements,
channel map, getting started); this file is the developer map. The source files
carry long explanatory header comments - read the header of a file before its body.

Repo: `bernardosabatini/LifetimePhotometry`, branch `main`.
MATLAB R2026a, `C:\MATLAB\R2026a\bin\matlab.exe` on the original machine (check
here). No Python there. Only toolbox: Data Acquisition, and only for the NI
backend. The analysis is deliberately toolbox-free (own Gaussian filter, own
percentile, `max-min` not `range`); keep it that way.

## What the project is
Frequency-domain fluorescence lifetime photometry. A 4-phase homodyne rig: a
modulated laser excites the sample, the detector signal is mixed with four
phase-shifted copies of the modulation (VIF1-4, 0/90/180/270 deg), plus a DC
intensity channel (VDC). From the four mixer channels the app computes, per
block of samples, a phasor (S, G), a phase angle theta, and a lifetime
tau = tan(theta)/omega. A voltage-controlled **phase shifter** (ao1, 0-10 V) is
swept during **Calibration** to measure the true phase of each mixer channel.

Channels: `ai0-ai3` VIF1-4, `ai4` VDC, optional `ai5` phase-shifter loopback
(scored against the command, never used as the phase axis). Outputs: `ao0`
laser power (a control voltage), `ao1` phase shifter, `port0/line0` shutter TTL.
The laser "power" is a **fraction 0-1**; the volts for dark and full come from
the `powerMin`/`powerMax` spinners ("Power fraction range"), so an inverted
attenuator (dark at 5 V, full at 0 V) needs no special casing anywhere. Convert
only via `flimir_power_to_volts` / `flimir_volts_to_power`.

## Order of operations on a rig
1. **Setup Acquisition** - validates the device, fixes channel list, sample rate,
   save directory. A prerequisite for Dark and Calibrate.
2. **Dark** (`dark_calibration.m`) - laser physically blocked; measures per-channel
   offsets. Stored as `app.darkCalibration` (`offsetVIF` 1x4, `offsetDC`,
   `invertIntensity`, `timestamp`, `stable`, `stats`).
3. **Calibrate** / **Avg Calibrate** (`calibration.m`) - phase shifter sweep,
   fitted into `app.mixerCalibration`.
4. **Start Acquisition** - streams, writes raw file, computes lifetime live if a
   valid calibration exists.

## Files
| File | Role |
| --- | --- |
| `FLIMIR_DataAcq.m` | The whole app: one function (~3,900 lines) building a uifigure, with everything else as nested functions. `app` is a struct of handles and state shared by closure. |
| `FlimirDaqDevice.m` | Abstract backend interface. Subclasses: `FlimirDaqNI`, `FlimirDaqLabJack` (T7 via LJM .NET), `FlimirDaqSimulated` (full forward model of the rig, no hardware). GUI, calibration and analysis never name a vendor. |
| `flimir_daq_backends.m` | Finds backends by reflection: drop a new `FlimirDaqDevice` subclass on the path and it appears in the Backend menu. |
| `calibration.m` | The phase shifter sweep (see below). |
| `calculate_phase_calibration.m` | Sweep data -> `results` incl. `results.mixerCalibration`. Per-ramp fit (`processOneRamp`, `pcbPhaseEstimate` gradient descent), cross-ramp comparison (`compareRamps`), averaging (`averageRamps`), loopback check (`checkPhaseMonitor`), console summary. |
| `calculate_tau_s_g.m` | Per-block `[tau, s, g, detail] = f(data, sampleRate, mixerCalibration)`. Returns NaN unless the calibration has all required fields. |
| `dark_calibration.m` | Offsets with the beam blocked, with a stability check. |
| `fast_power_scan.m` | Bisects for the largest power fraction whose mixer peaks stay under a set point (about a second). |
| `flimir_estimate_phasors.m` | Least-squares S, G, theta, R from four mixer channels given their phases. Used by both the fit and the live path. |
| `flimir_gaussian_lp.m` | Gaussian low-pass (`sd` in samples = rate/cutoff) that does not shift DC. |
| `flimir_mixer_saturation.m` | Detects mixer channels pinned at the input rail. A clipped channel still fits a phase, confidently wrong, so this is checked everywhere. |
| `flimir_apply_intensity_sign.m` | Multiplies ai4 by -1 for a negative-going detector. Applied before anything else; the flag is saved in metadata. |
| `flimir_save_calibration.m` / `flimir_load_calibration.m` | Archive/reload a sweep: one variable `calibrationData` in `<timestamp>_<kind>_calibration.mat` (kind `phase` or `dark`), including raw traces so it can be reprocessed. Falls back to `userpath`/`tempdir` if the folder is unwritable. |
| `flimir_load_power_lut.m`, `flimir_estimate_power.m` | Optional measured volts-to-microwatts table; output only, shown as an estimate. |
| `pmt/` | Thorlabs PMT2100 control (`ThorlabsPMT.m`, a .NET shim). Detector HV is raised before calibration/runs and lowered after when "Link to Thorlabs PMT" is ticked. |
| `FLIMIR_default_settings.json` | Shipped default, selects the simulated backend. Settings files are loaded at startup (`startupSettingsFile`). |

## Key data structures
- **`mixerCalibration`** (what the live path needs): `phi_actual` 4x1 rad,
  `max_VIF`/`min_VIF` 1x4, `meanVDC`, `tau_bar` (s), `omega`, `laserFreq`,
  `offsetVIF`, `offsetDC`, `invertIntensity`, `k_est`, `o_est`, `MoverB`,
  `sourceRampSeconds`, `sourceRate`, `controlVoltRange`, `timestamp`.
- **`calibrationData`** (from `calibration.m`): `time`, `command` (nScans x 2:
  laser, phase), `ai` (nScans x 5 or 6), `sweeps` (struct array: `duration`,
  `startIdx`, `peakIdx`, `endIdx`), `rate`, `results`, `savedTo`, `mode`,
  `sampleKind`, `tauBarNs`, dark offsets, `invertIntensity`.
- **Run files** per acquisition, in the save dir: `<stamp>_data.bin` (raw doubles,
  interleaved, channels fastest, `nInputChannels` per sample, intensity already
  sign-corrected) and `<stamp>_metadata.mat` (`sampleRate`, `channelNames`,
  `mixerCalibration`, `calibrationValid`, `darkCalibration`, `invertIntensity`,
  `blockLog` with `blockLogColumns` = time_s, ao0_volts, powerFraction,
  lifetime_ns, S, G, intensity_V, plus `lifetimeSaved`, start/end times).

## calibration.m in brief
`calibration(app, mode, acquireFcn)`; `mode` is `multiscale` (1, 3, 10 s ramps,
compared; slowest usable one becomes the calibration) or `averaged` (ten 1 s
ramps, averaged). One continuous output waveform: rest, then each ramp 0 -> 10 V,
a 0.25 s hold at the top (so the analysis low-pass has real data past the peak
and the whole 0-10 V survives), rest. Laser is held at the current power;
shutter opens only if that is non-dark. Opens a live monitor figure with Abort
and Rerun. If auto-back-off is on and the mixers saturate, it steps the
attenuator down and repeats the sweep (capped at 20). Every sweep that produced
data is archived, adopted or not. Passing `acquireFcn` gives a hardware-free dry
run: `aiData = acquireFcn(rate, outputScans, onChunk)`.

Fit model per ramp: `VIF_i = o_i + k_i sin(phi_i + theta_V + phi_tau)`, with
`phi_tau = atan(tau_bar * omega)` removed at the end. theta is referenced to its
value over the 0 V baseline.

## GUI map (FLIMIR_DataAcq.m nested functions, by job)
- Setup/run: `setupAcquisition`, `startAcquisition`, `dataCallback` (per block:
  sign, saturation check, write raw, lifetime/phasor if `calibrationValid()`,
  chart append, block log row), `endAcquisition`, `nextRunFiles`.
- Calibration: `runDarkCalibration`, `runCalibration`, `reportCalibration`,
  `adoptDarkCalibration`, `applyCalibrationFile`, `calibrationValid`,
  `calibSampleChanged`, `setCalibButtonState`, `restoreAcquisitionSession`.
- Settings: `collectSettings` / `applySettings` (JSON round trip),
  `refreshSettingsSummary` (the read-only text pane), `updateModeLabel`.
- Laser/detector: `laserVoltsFor`, `laserOffVolts`, `applyOutputLevels`,
  `handleMixerSaturation`, `stepAttenuatorForBackoff`, `setDetectorPower`.
- Charts: `rebuildChartTraces`, `appendChartSample`, `redrawChart`, time-axis and
  raw-channel window helpers, `updatePhasorTrail`.
- Layout: left "Acquisition Settings" `leftGrid` has fixed numbered rows (20);
  right "Calibration" panel is `calibOuterGrid` (4 rows: action buttons, sample
  selector, refresh button, summary text).

## Done this session (all pushed to main)
1. **Calibration sample type** (`269642b`). Dropdown `app.calibSampleDropdown`
   (`reflection` / `fluorescence`) and `app.calibTauSpinner` (ns, default 2.4,
   enabled only for fluorescence). `calibration.m` passes `tauBar = ns*1e-9` to
   `calculate_phase_calibration` (reflection = 0 = zero shift). Persisted in
   settings JSON as `calibSample` / `calibTauNs`, in the sweep record as
   `sampleKind` / `tauBarNs`. The fitting code already handled `tauBar`; the GUI
   just never supplied it.
2. **No valid calibration** (`3814faa`). `calibrationValid()` = required fields
   finite, `meanVDC ~= 0`, `invertIntensity` matches the checkbox. If not valid a
   run still saves all raw data, plots intensity only, leaves lifetime/phasor
   NaN; metadata gets `calibrationValid` and `darkCalibration` for post hoc use.

3. **Display dark subtraction, detector fix, layout** (2026-12-10). Run panel
   checkbox `app.subtractDarkCheck` ("Subtract dark intensity", default on,
   settings key `subtractDarkIntensity`): the plotted intensity has
   `darkCalibration.offsetDC` taken off (`displayDarkOffset`, which returns 0
   with no Dark or a Dark taken with the other inversion). Display only - the
   raw file and blockLog `intensity_V` stay as measured. `app.chartDarkOffset`
   is what the chart buffer currently has subtracted; toggling shifts the
   buffer. `detectorSelectionChanged` no longer drops Setup (it used to leave
   Setup, Start, Dark and Calibrate all disabled); it reopens the detector and
   only invalidates if that fails. `invalidateSetup` now uses
   `setCalibButtonState`. Detector dropdown is locked during a run. Settings
   column: 24 px rows, 5 px spacing, scrollable, table row gets an 80 px
   minimum via `fitLeftGrid` when the window is short.
   **Warning:** on the rig PC `FLIMIR_default_settings.json` is overwritten by
   the app (NI backend, Dev1). Tests must force the simulated backend; never
   commit that file's local changes or users' own settings files.
4. **100 ms readouts, PMT trip flag/reset, PMT fixes** (2026-12-10). Run panel
   "Last 100 ms average" boxes (`updateRecentReadouts`): `app.recentRaw` holds
   the last 100 ms of ai0-ai4 across blocks; lifetime is `calculate_tau_s_g`
   on that window, intensity its ai4 mean minus `displayDarkOffset`.
   Thorlabs PMT (head 00AH1994, tested for real with the shutter closed):
   - SAFETY (713) is 1 = healthy, 0 = tripped (from PMT2100_Control's IL:
     shows "TRIP" when the value is 0). `isTripped` had it backwards.
   - Reset = enable off then on (`resetTrip`), as the vendor GUI does.
   - `powerOn` stages bandwidth 80 MHz (full; SDK starts it at 0).
   - Run panel row 7: "PMT: OK/TRIPPED" + Reset PMT, polled each 1 s by a
     timer while the head is open; collapsed unless the detector is the
     Thorlabs PMT. `ThorlabsPMT.Busy` stops a poll landing mid-apply.
   - Ticking Link with Detector = None now selects the PMT (it used to do
     nothing silently - the likely "auto control doesn't work").
   - The MATLAB saved path on the rig PC includes the old clone at
     Documents\GitHub\LifetimePhotometry (root and pmt). The app never added
     its own pmt folder, so it used the old ThorlabsPMT. It now addpaths its
     own folder and pmt at startup.
   - Head sanity checks: offset param 751 = +0.1 V moves ai4 1.41 -> 10.4 V,
     so commands reach the head; HV 0-50% shuttered moves ai4 only ~2 mV.
   - Removed the old Documents clone from the saved MATLAB path (pathdef in
     Program Files; backup was taken in the session scratchpad).
5. **Recalculate calibration** (2026-12-10). Settings > Calibration, button
   beside the lifetime box (`recalculateCalibration`). Loads the current
   calibration file, re-runs `calculate_phase_calibration` on its recorded
   sweep with the panel's sample type/tau (dark offsets, inversion and
   combine mode from the file), saves `<ts>_recalc_phase_calibration.mat`
   (fields `recalculatedFrom`, `previousTauBarNs`, ...) and adopts it.
   Enabled only when the current calibration is a file on disk. Test:
   every phi_actual shifts by exactly atan(w*3ns)-atan(w*2.4ns), and going
   back to 2.4 ns reproduces the original bit for bit.

## Not done / not verified
- Neither change has been through a full simulated sweep or acquisition. Verified
  only that the GUI builds headlessly and the new controls/labels render.
- Fluorescence path untested on a real sample; a reflection and a sample of known
  tau should give the same lifetimes afterwards.
- No post hoc calibration tool exists yet. The run file and metadata hold what it
  needs; nothing reads them back, calibrates, and recomputes lifetime.

## Testing without hardware
**Automated end-to-end test:** `matlab -batch "cd tests; run_simtest"` (about a
minute). It drives the real GUI on the simulated backend through startup/Setup,
Dark, Calibrate, a run, Avg Calibrate and a second run, then checks the files
against the simulator's truth (dark offsets, relative mixer phases, .bin size,
lifetimes in 2-3 ns, phasors on the two-state chord). `run_simtest('reflection')`
exercises the tauBar = 0 path. Data goes under `tempdir`; the `tests/stubs`
dialog stubs are on the path only during the test. Exits non-zero on failure.
First run 2026-12-10: all checks passed. The simulator has no reflection
sample (its reference is a 2.4 ns dye), so the reflection path runs but its
lifetimes are not checked against a correct answer.

Manual poking: run `matlab -batch`. Use the simulated backend (`FLIMIR_default_settings.json`).
- Startup calls `uigetfile`, which blocks in batch. Put a stub `uigetfile.m` on the
  path returning `FLIMIR_default_settings.json` and the repo folder.
- Find the figure with `findall(groot,'Type','figure')`, call callbacks directly
  (`btn.ButtonPushedFcn()`), `exportapp(fig,'x.png')` for layout checks, and
  always `set(f,'CloseRequestFcn',''); delete(f)` before exiting.
- Nested functions are not reachable from outside; to test one, copy the file to a
  scratch folder and stash its handle in `app.fig.UserData`.
- Use a nested function, not an anonymous handle, to read live `app` state
  (anonymous handles capture `app` by value).
- Acquisition runs write `_data.bin`/`_metadata.mat` into the save directory;
  check timestamps before cleaning up strays, they may be real data.

## Working preferences
- Always commit and push finished work straight to `main` (no feature
  branches). Commit messages end with the `Co-Authored-By` line from the
  session's attribution instructions.
- On this machine the repo is at `C:\GitHub\LifetimePhotometry`; git is not on
  PATH, use GitHub Desktop's bundled
  `%LOCALAPPDATA%\GitHubDesktop\app-*\resources\app\git\cmd\git.exe`.
  MATLAB R2026a is at `C:\Program Files\MATLAB\R2026a\bin\matlab.exe`.
- Git warns about LF -> CRLF on these files; harmless.
- Keep replies short and say plainly what was and was not verified.
