function [f, p, idx] = uigetfile(varargin)
% Test stub: always pick the test settings file.
f = getappdata(groot, 'SIMTEST_settingsName');
p = getappdata(groot, 'SIMTEST_settingsDir');
idx = 1;
fprintf('[uigetfile] -> %s\n', fullfile(p, f));
end
