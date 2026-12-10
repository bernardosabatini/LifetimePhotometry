function pass = run_simtest(sampleKind, runSeconds)
%RUN_SIMTEST  Headless end-to-end test of FLIMIR_DataAcq on the simulated rig.
%
%   pass = run_simtest()
%   pass = run_simtest(sampleKind, runSeconds)
%
%   Drives the real GUI with no hardware and no person:
%       startup (Setup runs automatically from a generated settings file)
%       -> Dark -> Calibrate (multiscale) -> acquisition
%       -> Avg Calibrate -> acquisition
%       -> Recalculate at 3.0 ns, then back at 2.4 ns (no new sweep)
%   then checks what was written to disk against the simulator's truth:
%       - dark offsets match FlimirDaqSimulated.ChannelOffsets / DcDark
%       - fitted mixer phases match NominalPhases + PhaseErrors (relative
%         to channel 1, within 1 deg)
%       - each run's .bin size matches nSamplesWritten, the metadata says
%         the calibration was valid, every block has a lifetime
%       - fluorescence only: lifetimes lie in the 2-3 ns range of the
%         simulated two-state sample, and the phasors lie on the chord
%         between the 2 ns and 3 ns single-exponential points
%
%   sampleKind   'fluorescence' (default) or 'reflection'.  The simulator's
%                calibration sample is a 2.4 ns dye, so 'fluorescence' with
%                tau 2.4 ns is the correct setting.  'reflection' runs the
%                same path with tauBar = 0; the lifetimes then come out about
%                2.4 ns short, which is correct for that mistake, so the
%                lifetime-value checks are skipped for it.
%   runSeconds   length of each acquisition (default 6 s)
%
%   Run from a shell (takes about a minute):
%       matlab -batch "cd tests; run_simtest"
%   In -batch mode a failed check makes MATLAB exit non-zero.
%
%   Dialogs are answered by the stubs in tests/stubs (uiconfirm picks the
%   default option, uialert prints, uigetfile returns the test settings
%   file).  They are put on the path only for the test and removed after,
%   so never add tests/stubs to the path yourself.  Data goes to a fresh
%   folder under tempdir, and MATLAB's remembered "last settings file"
%   preference is restored afterwards.

if nargin < 1 || isempty(sampleKind), sampleKind = 'fluorescence'; end
if nargin < 2 || isempty(runSeconds), runSeconds = 6; end
sampleKind = validatestring(sampleKind, {'fluorescence', 'reflection'});

here  = fileparts(mfilename('fullpath'));
repo  = fileparts(here);
stubs = fullfile(here, 'stubs');
dataDir = fullfile(tempdir, 'flimir_simtest', ['data_' sampleKind]);
if isfolder(dataDir), rmdir(dataDir, 's'); end
mkdir(dataDir);
fprintf('Test data: %s\n', dataDir);

addpath(repo);
addpath(stubs);          % on top, so the dialog stubs win
dropStubs = onCleanup(@() rmpath(stubs));

% Keep the user's real "last settings file" preference untouched
hadPref = ispref('FLIMIR', 'lastSettingsFile');
oldPref = [];
if hadPref, oldPref = getpref('FLIMIR', 'lastSettingsFile'); end
restorePref = onCleanup(@() restoreThePref(hadPref, oldPref));

% Settings: shipped defaults + a save folder, a laser level and the sample.
% The defaults file is also what the app saves over on a real rig, so
% everything that could reach hardware or change the expected numbers is
% forced here: this test must never set up a real board.
s = jsondecode(fileread(fullfile(repo, 'FLIMIR_default_settings.json')));
s.backend = 'FlimirDaqSimulated';
s.device = 'Sim1';
s.detector = 'none';
s.pmtLinked = false;
s.invertIntensity = false;
s.powerMinVolts = 5;
s.powerMaxVolts = 0;
s.sampleRateHz = 1000;
s.updateIntervalSeconds = 0.1;
s.phaseShifterV = 0;
s.calibrationFile = '';
s.powerLutFile = '';
s.extraChannels = {};
if isfield(s, 'windows'), s = rmfield(s, 'windows'); end
s.saveDirectory = dataDir;
s.laserPower = 0.6;               % 5 -> 0 V range, so 2.0 V = sim reference
s.calibSample = sampleKind;
s.calibTauNs = 2.4;               % the simulator's reference dye
fid = fopen(fullfile(dataDir, 'simtest_settings.json'), 'w');
fprintf(fid, '%s', jsonencode(s));
fclose(fid);
setappdata(groot, 'SIMTEST_settingsName', 'simtest_settings.json');
setappdata(groot, 'SIMTEST_settingsDir', dataDir);

pass = true;
    function check(cond, what)
        if cond
            fprintf('  PASS  %s\n', what);
        else
            fprintf('  FAIL  %s\n', what);
            pass = false;
        end
    end

%% Startup (runs Setup automatically when the settings are complete)
fprintf('\n===== STARTUP =====\n');
FLIMIR_DataAcq();
drawnow;
figs = findall(groot, 'Type', 'figure');
fig = figs(arrayfun(@(f) ~isempty(findall(f, 'Type', 'uibutton', ...
    'Text', 'Start Acquisition')), figs));
check(isscalar(fig), 'app figure found');
backendDd = findall(fig, 'Type', 'uidropdown', '-function', ...
    @(h) any(strcmp(h.ItemsData, 'FlimirDaqSimulated')));
assert(isscalar(backendDd) && strcmp(backendDd.Value, 'FlimirDaqSimulated'), ...
    'run_simtest:notSimulated', ...
    'The app is not on the simulated backend - stopping before touching hardware.');
btn = @(txt) findall(fig, 'Type', 'uibutton', 'Text', txt);
startBtn = btn('Start Acquisition');
check(strcmp(startBtn.Enable, 'on'), 'Setup ran at startup (Start enabled)');

%% Dark
fprintf('\n===== DARK =====\n');
press(btn('Dark'));
darkFiles = dir(fullfile(dataDir, '*_dark_calibration.mat'));
check(isscalar(darkFiles), 'dark calibration archived');

%% Multiscale calibration and a run
fprintf('\n===== CALIBRATE (multiscale) =====\n');
press(btn('Calibrate'));
check(numel(dir(fullfile(dataDir, '*_phase_calibration.mat'))) == 1, ...
    'phase calibration archived');
check(strcmp(startBtn.Enable, 'on'), 'session restored after sweep');

fprintf('\n===== ACQUISITION 1 =====\n');
r1 = acquire(dataDir, startBtn, btn('End Acquisition'), runSeconds);

%% Dark subtraction on the displayed intensity (display only)
fprintf('\n===== DARK SUBTRACTION ON THE CHART =====\n');
dk = load(fullfile(dataDir, darkFiles(1).name)).calibrationData.offsetDC;
cbs = findall(fig, 'Type', 'uicheckbox');
subDark = cbs(strcmp({cbs.Text}, 'Subtract dark intensity'));
check(isscalar(subDark) && subDark.Value, 'subtract-dark checkbox present and on by default');
iLine = findall(fig, 'Type', 'line', 'Color', [0.8 0.2 0]);
logI = r1.blockLog(:, strcmp(r1.cols, 'intensity_V'));
shown = iLine(1).YData(isfinite(iLine(1).YData));
check(~isempty(shown) && all(ismembertol(shown, logI - dk, 1e-9, 'DataScale', 1)), ...
    sprintf('plotted intensity = logged intensity - dark (%.1f mV)', 1000 * dk));
subDark.Value = false;
subDark.ValueChangedFcn(subDark, []);
shown = iLine(1).YData(isfinite(iLine(1).YData));
check(all(ismembertol(shown, logI, 1e-9, 'DataScale', 1)), ...
    'unticking it puts the plotted intensity back to the logged value');
subDark.Value = true;
subDark.ValueChangedFcn(subDark, []);

%% 100 ms readouts
fprintf('\n===== 100 ms READOUTS =====\n');
ltBox = findall(fig, 'Type', 'uieditfield', '-function', @(h) startsWith(h.Tooltip, 'Lifetime estimated'));
inBox = findall(fig, 'Type', 'uieditfield', '-function', @(h) startsWith(h.Tooltip, 'Mean of ai4'));
check(isscalar(ltBox) && isscalar(inBox), '100 ms lifetime and intensity boxes present');
ltShown = sscanf(ltBox.Value, '%f');
inShown = sscanf(inBox.Value, '%f');
fprintf('  shown: "%s", "%s"\n', ltBox.Value, inBox.Value);
check(isscalar(ltShown) && ltShown > 1.9 && ltShown < 3.1, '  lifetime readout in the 2-3 ns range');
lastI = logI(end) - dk;      % 100 ms = the last 0.1 s block at these settings
check(isscalar(inShown) && abs(inShown / 1000 - lastI) < 1e-4, ...
    '  intensity readout = last 100 ms mean minus dark');
tripLbl = findall(fig, 'Type', 'uilabel', '-function', @(h) startsWith(h.Text, 'PMT'));
check(isscalar(tripLbl) && ~tripLbl.Visible && ~btn('Reset PMT').Visible, ...
    'PMT trip flag and Reset hidden with no Thorlabs PMT selected');

%% Changing the detector must not lock out the calibration buttons
fprintf('\n===== DETECTOR CHANGE =====\n');
det = findall(fig, 'Type', 'uidropdown', '-function', ...
    @(h) any(strcmp(h.ItemsData, 'thorlabsPMT2100')));
det.Value = 'none';
det.ValueChangedFcn(det, []);
drawnow;
check(all(strcmp({btn('Calibrate').Enable, btn('Dark').Enable, ...
    btn('Avg Calibrate').Enable, startBtn.Enable}, 'on')), ...
    'Calibrate, Dark, Avg Calibrate and Start still enabled after a detector change');

%% Averaged calibration and a run
fprintf('\n===== CALIBRATE (averaged) =====\n');
press(btn('Avg Calibrate'));
phaseFiles = dir(fullfile(dataDir, '*_phase_calibration.mat'));
check(numel(phaseFiles) == 2, 'second phase calibration archived');

fprintf('\n===== ACQUISITION 2 =====\n');
r2 = acquire(dataDir, startBtn, btn('End Acquisition'), runSeconds);

%% Recalculate the calibration at a new lifetime, without a sweep
fprintf('\n===== RECALCULATE CALIBRATION =====\n');
calEdit = findall(fig, 'Type', 'uieditfield', '-function', ...
    @(h) endsWith(h.Value, '_phase_calibration.mat'));
origFile = calEdit(1).Value;
orig = load(origFile).calibrationData;
tauSp = findall(fig, 'Type', 'uispinner', 'Tooltip', ...
    'Lifetime of the fluorescent calibration sample (ns).');
nBefore = numel(dir(fullfile(dataDir, '*_phase_calibration.mat')));
tauSp.Value = 3.0;
t0 = tic;
press(btn('Recalculate'));
recalcSecs = toc(t0);
recFiles = dir(fullfile(dataDir, '*_recalc_phase_calibration.mat'));
check(isscalar(recFiles), sprintf('recalculated file archived (%.1f s, no sweep)', recalcSecs));
check(numel(dir(fullfile(dataDir, '*_phase_calibration.mat'))) == nBefore + 1, ...
    '  no new sweep was recorded');
rec = load(fullfile(dataDir, recFiles(1).name)).calibrationData;
check(rec.tauBarNs == 3.0 && strcmp(rec.recalculatedFrom, origFile), ...
    '  records the new lifetime and its source');
check(isequal(rec.ai, orig.ai), '  same recorded sweep as the source');
w0 = orig.results.mixerCalibration.omega;
dPhi = atan(w0 * 3.0e-9) - atan(w0 * 2.4e-9);
shift = wrapPi(rec.results.mixerCalibration.phi_actual(:) - ...
    orig.results.mixerCalibration.phi_actual(:));
fprintf('  phase shift per channel (deg) %s, expected %.3f\n', ...
    mat2str(rad2deg(shift'), 4), rad2deg(dPhi));
check(max(abs(abs(shift) - abs(dPhi))) < 1e-6, ...
    '  every mixer phase moves by the change in atan(omega*tau)');
check(strcmp(calEdit(1).Value, fullfile(dataDir, recFiles(1).name)), ...
    '  recalculated calibration is now the current one');
% Back to the original lifetime: must reproduce the original fit exactly
pause(1.1);                 % next file gets a different timestamp
tauSp.Value = 2.4;
press(btn('Recalculate'));
recFiles = dir(fullfile(dataDir, '*_recalc_phase_calibration.mat'));
[~, newest] = max([recFiles.datenum]);
back = load(fullfile(dataDir, recFiles(newest).name)).calibrationData;
d = max(abs(back.results.mixerCalibration.phi_actual(:) - ...
    orig.results.mixerCalibration.phi_actual(:)));
check(numel(recFiles) == 2 && d < 1e-12, ...
    sprintf('  recalculating at 2.4 ns reproduces the original (max diff %.1g rad)', d));

%% Close the app before checking, so a failed check cannot leave it open
set(fig, 'CloseRequestFcn', '');
delete(findall(groot, 'Type', 'figure'));

%% Checks
fprintf('\n===== CHECKS (%s calibration) =====\n', sampleKind);
sim = FlimirDaqSimulated('Sim1');
dd = load(fullfile(dataDir, darkFiles(1).name)).calibrationData;
fprintf('dark offsetVIF (mV): %s   offsetDC %.2f mV\n', ...
    mat2str(1000 * dd.offsetVIF, 3), 1000 * dd.offsetDC);
check(max(abs(dd.offsetVIF(:) - sim.ChannelOffsets(:))) < 2e-3, ...
    'dark offsets match simulator (within 2 mV)');
check(abs(dd.offsetDC - sim.DcDark) < 2e-3, 'dark DC level matches simulator');

truePhi = sim.NominalPhases(:) + sim.PhaseErrors(:);
relT = wrapPi(truePhi - truePhi(1));
[~, order] = sort({phaseFiles.name});
for k = order
    c = load(fullfile(dataDir, phaseFiles(k).name)).calibrationData;
    mc = c.results.mixerCalibration;
    rel = wrapPi(mc.phi_actual(:) - mc.phi_actual(1));
    errDeg = rad2deg(rel - relT);
    fprintf('%s  mode=%s sample=%s tauBar=%g ns ramp=%g s\n', ...
        phaseFiles(k).name, c.mode, c.sampleKind, c.tauBarNs, ...
        mc.sourceRampSeconds);
    fprintf('  phi_actual (deg) %s ; relative error vs sim (deg) %s\n', ...
        mat2str(rad2deg(mc.phi_actual(:)'), 4), mat2str(errDeg', 3));
    check(strcmp(c.sampleKind, sampleKind), '  sample kind recorded');
    check(max(abs(errDeg)) < 1, ...
        '  relative mixer phases within 1 deg of simulator');
end

% The 2 ns and 3 ns single-exponential phasors bound the two-state sample
w = 2 * pi * sim.LaserFreq;
tk = sim.StateLifetimes;
gk = 1 ./ (1 + (w * tk).^2);
sk = w * tk ./ (1 + (w * tk).^2);
a = [gk(1) sk(1)];
u = ([gk(2) sk(2)] - a) / norm([gk(2) sk(2)] - a);
for r = [r1 r2]
    check(r.nSamples > 0, sprintf('run %s wrote samples (%d)', r.stamp, r.nSamples));
    check(r.fileSamples == r.nSamples, '  .bin size matches nSamplesWritten');
    check(r.calibrationValid, '  metadata says calibration valid');
    lt = r.blockLog(:, strcmp(r.cols, 'lifetime_ns'));
    S  = r.blockLog(:, strcmp(r.cols, 'S'));
    G  = r.blockLog(:, strcmp(r.cols, 'G'));
    P = [G S] - a;
    dist = abs(P(:, 1) * u(2) - P(:, 2) * u(1));
    fprintf(['  blocks %d, lifetime ns: min %.3f median %.3f max %.3f; ' ...
        'phasor distance from chord: median %.4f max %.4f\n'], numel(lt), ...
        min(lt), median(lt, 'omitnan'), max(lt), median(dist), max(dist));
    check(all(isfinite(lt)), '  every block has a lifetime');
    if strcmp(sampleKind, 'fluorescence')
        lo = 1e9 * tk(1) - 0.1;
        hi = 1e9 * tk(2) + 0.1;
        check(all(lt > lo & lt < hi), ...
            sprintf('  lifetimes within %.1f-%.1f ns', lo, hi));
        check(median(dist) < 0.01, ...
            '  phasors on the two-state chord (median distance < 0.01)');
    end
end

if pass
    fprintf('\nALL CHECKS PASSED\n');
else
    fprintf('\nSOME CHECKS FAILED\n');
    if batchStartupOptionUsed
        error('run_simtest:failed', 'Some checks failed.');
    end
end
end

% ----------------------------------------------------------------------
function press(b)
    assert(isscalar(b), 'button not found');
    if ~strcmp(b.Enable, 'on')
        fprintf('  (button "%s" is disabled)\n', b.Text);
    end
    b.ButtonPushedFcn(b, []);
    drawnow;
end

function r = acquire(dataDir, startBtn, endBtn, secs)
    press(startBtn);
    t0 = tic;
    while toc(t0) < secs
        pause(0.05);        % lets the simulator's input timer fire
    end
    press(endBtn);
    metas = dir(fullfile(dataDir, '*_metadata.mat'));
    [~, i] = max([metas.datenum]);
    m = load(fullfile(dataDir, metas(i).name));
    r.stamp = erase(metas(i).name, '_metadata.mat');
    r.nSamples = m.nSamplesWritten;
    info = dir(m.dataFile);
    r.fileSamples = info.bytes / 8 / m.nInputChannels;
    r.calibrationValid = m.calibrationValid;
    r.blockLog = m.blockLog;
    r.cols = m.blockLogColumns;
    fprintf('run %s: %d samples, %d blocks, %d channels\n', r.stamp, ...
        r.nSamples, size(m.blockLog, 1), m.nInputChannels);
end

function x = wrapPi(x)
    x = mod(x + pi, 2 * pi) - pi;
end

function restoreThePref(had, old)
    try
        if had
            setpref('FLIMIR', 'lastSettingsFile', old);
        elseif ispref('FLIMIR', 'lastSettingsFile')
            rmpref('FLIMIR', 'lastSettingsFile');
        end
    catch
    end
end
