function choice = uiconfirm(~, msg, title, varargin)
% Test stub: answer every confirmation with its default option.
opts = {'OK', 'Cancel'};
def = 1;
for k = 1:2:numel(varargin)
    switch lower(varargin{k})
        case 'options', opts = varargin{k+1};
        case 'defaultoption', def = varargin{k+1};
    end
end
if ischar(def) || isstring(def)
    choice = char(def);
else
    choice = opts{def};
end
fprintf('\n[uiconfirm] %s -> %s\n%s\n', title, choice, msg);
end
