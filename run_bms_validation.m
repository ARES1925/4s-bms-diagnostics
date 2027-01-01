function run_bms_validation
% RV-BMS-Diagnostics-01 | repeatable model validation
% Place this file beside BMS_4S_Pack_Model.slx, save your model, then run
% run_bms_validation. Requires MATLAB and Simulink (R2025a or later suggested).
% No physical battery testing; all tests use the existing simulation.
%
% SimulationInput overrides are temporary. Signal logging settings are
% restored on exit, and the original SLX file is never overwritten.

root = fileparts(mfilename('fullpath'));
mdl = 'BMS_4S_Pack_Model';
modelFile = fullfile(root,[mdl '.slx']);
assert(isfile(modelFile),'Place this script beside BMS_4S_Pack_Model.slx.');
load_system(modelFile);
assert(strcmpi(get_param(mdl,'Dirty'),'off'), ...
    'Save the open BMS model first (Ctrl+S), then rerun this function.');
assert(strcmpi(get_param(mdl,'FileName'),modelFile), ...
    'A different copy of BMS_4S_Pack_Model is loaded. Close it and try again.');

% Discover the user-created blocks after subsystem grouping.
steps = find_system(mdl,'LookUnderMasks','none','FollowLinks','off','BlockType','Step');
assert(numel(steps)==2,'Expected exactly two Step blocks. Check Current_Profile.');
stepTimes = cellfun(@(b) str2double(get_param(b,'Time')),steps);
assert(all(isfinite(stepTimes)) && numel(unique(stepTimes))==2, ...
    'Set the two Step times to 120 and 720, then retry.');
[~,idx] = sort(stepTimes);
steps = steps(idx);

biases = find_system(mdl,'LookUnderMasks','none','FollowLinks','off','BlockType','Bias');
assert(numel(biases)==1,'Expected one thermal Bias block. Check Thermal_Model.');
thermalBias = biases{1};

% Locate the signal source connected to each existing Scope or Display.
% Aliases are used only as exact normalized name matches. No guessed data.
signals = {
    'current_A',       {'Pack Current','Pack_Current'}
    'soc',             {'Cell SOC','Cell_SOC'}
    'pack_voltage_V',  {'Pack Voltage','Pack_Voltage'}
    'cell_voltage_V',  {'Cell Voltage','Cell Voltages','Cell_Voltage'}
    'bleed_A',         {'Balancing Current','Balancing_Current'}
    'temperature_C',   {'Cell Temperature','Cell_Temperature'}
    'voltage_spread_V',{'Voltage Difference','Voltage_Difference'}
    'protection',      {'Protection Fault','Protection_Fault'}
    'imbalance',       {'Imbalance Alert','Imbalance_Alert'}
    'charge_Ah',       {'Discharged_Ah','Discharged Ah'}
    'capacity_Ah',     {'Estimated_Capacity_Ah','Estimated Capacity Ah'}
    'soh_pct',         {'Cell_SOH','Cell SOH'}
    'ready',           {'SOH_Ready','SOH Ready'}
    'weakest',         {'Weakest_Cell','Weakest Cell'}
    'min_soh_pct',      {'Minimum_SOH','Minimum SOH'}
    'maintenance',     {'Maintenance_Alert','Maintenance_Alert1','Maintenance Alert'}
    };
scopePaths = find_system(mdl,'LookUnderMasks','none','FollowLinks','off','BlockType','Scope');
displayPaths = find_system(mdl,'LookUnderMasks','none','FollowLinks','off','BlockType','Display');
sinks = [scopePaths(:); displayPaths(:)];
ports = zeros(size(signals,1),1);
for k = 1:size(signals,1)
    sink = findSink(sinks,signals{k,2});
    ports(k) = sourcePort(sink);
end
assert(numel(unique(ports))==numel(ports), ...
    'Two diagnostic channels share a source port. Verify the Scope/Display wiring.');

% Save original logging settings before touching any port.
props = {'DataLogging','DataLoggingNameMode','DataLoggingName'};
old = cell(numel(ports),numel(props));
for k=1:numel(ports)
    for j=1:numel(props)
        old{k,j}=get_param(ports(k),props{j});
    end
end
cleanup = onCleanup(@() restoreLogging(mdl,ports,old)); %#ok<NASGU>
for k=1:numel(ports)
    set_param(ports(k),'DataLogging','on', ...
        'DataLoggingNameMode','Custom','DataLoggingName',signals{k,1});
end

% Each run receives its own measurement folders; previous data is untouched.
stamp = char(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
outputDir = fullfile(root,'results',['validation_' stamp]);
figureDir = fullfile(root,'figures',['validation_' stamp]);
docDir = fullfile(root,'docs');
mkdir(outputDir); mkdir(figureDir);
if ~isfolder(docDir), mkdir(docDir); end

% scenario, Step1 initial/final, Step2 initial/final, ambient, duration
cases = {
    'normal_soh',   0,    1,    0, 1, 25, 1520;
    'balancing',   -0.5, -0.5, 0, 0, 25, 360;
    'overcurrent',  1,    5,    0, 0, 25, 360;
    'thermal',      1,    1,    0, 0, 50, 360
    };
summary = repmat(emptyRow(),size(cases,1),1);
fprintf('\nRV BMS validation: %s\n',stamp);
for k=1:size(cases,1)
    name = cases{k,1};
    summary(k).Test = string(name);
    fprintf('\nRunning %s ...\n',name);
    try
        in = Simulink.SimulationInput(mdl);
        in = setModelParameter(in,'StopTime',num2str(cases{k,7}), ...
            'SignalLogging','on','SignalLoggingName','bmsValidationLogs', ...
            'ReturnWorkspaceOutputs','on');
        in = setStep(in,steps{1},120,cases{k,2},cases{k,3});
        in = setStep(in,steps{2},720,cases{k,4},cases{k,5});
        in = setBlockParameter(in,thermalBias,'Bias',num2str(cases{k,6}));
        out = sim(in);
        ds = out.get('bmsValidationLogs');
        assert(isa(ds,'Simulink.SimulationData.Dataset'),'Signal logging did not return a Dataset.');

        d = struct;
        for j=1:size(signals,1)
            tag = signals{j,1};
            element = ds.getElement(tag);
            [t,y] = seriesData(element.Values);
            assert(~isempty(t),'No samples logged for %s.',tag);
            d.(tag) = struct('t',t,'y',y);
            assert(size(y,1)==numel(t),'Unexpected sample dimension in %s.',tag);
        end
        assert(size(d.soc.y,2)==4 && size(d.cell_voltage_V.y,2)==4 ...
            && size(d.bleed_A.y,2)==4 && size(d.capacity_Ah.y,2)==4 ...
            && size(d.soh_pct.y,2)==4, ...
            'Expected four cell channels. Check Mux ordering and estimator outputs.');

        % Preserve original sample times separately for every signal.
        caseDir = fullfile(outputDir,name);
        mkdir(caseDir);
        for j=1:size(signals,1)
            tag = signals{j,1};
            series = d.(tag);
            col = arrayfun(@(n) sprintf('Ch%d',n),1:size(series.y,2),'UniformOutput',false);
            T = array2table([series.t series.y], ...
                'VariableNames',[{'Time_s'},col]);
            writetable(T,fullfile(caseDir,[tag '.csv']));
        end

        r = metrics(name,d);
        [passed,note] = validateCase(name,d,r,cases{k,7});
        r.Status = string('FAIL');
        if passed, r.Status = string('PASS'); end
        r.Note = string(note);
        summary(k) = r;

        try
            disp('Plot export deferred.');
        catch plotErr
            summary(k).Note = summary(k).Note + " | Plot export: " + string(plotErr.message);
            warning('Plot export for %s: %s',name,plotErr.message);
        end
        fprintf('%s: %s\n',name,char(r.Status));
    catch err
        summary(k).Status = "ERROR";
        summary(k).Note = string(err.message);
        fprintf(2,'%s: %s\n',name,err.message);
    end
end

% Restore signal logging before exporting the architecture, so figures
% show the original model rather than temporary logging badges.
clear cleanup

T = struct2table(summary);
writetable(T,fullfile(outputDir,'validation_summary.csv'));
disp(T(:,{'Test','Status','FinalCharge_Ah','PeakTemp_C','FinalFault','WeakestCell','MinSOH_pct','Note'}));

% Preserve any figures exported previously. Missing architecture exports
% are attempted without changing the saved model.
try
    packPng = fullfile(root,'figures','01_BMS_Architecture.png');
    if ~isfile(packPng)
        print(['-s' mdl],'-dpng','-r300',packPng);
    end
    cellPng = fullfile(root,'figures','02_Cell_Model.png');
    cellModel = fullfile(root,'BMS_Cell_Model.slx');
    if ~isfile(cellPng) && isfile(cellModel)
        load_system(cellModel);
        print('-sBMS_Cell_Model','-dpng','-r300',cellPng);
    end
catch err
    warning('Architecture export: %s',err.message);
end

readmePath = fullfile(root,'README.md');
if isfile(readmePath)
    readmePath = fullfile(docDir,['README_validation_' stamp '.md']);
end
writeReadme(readmePath,summary,stamp,root);
writeLinkedIn(fullfile(docDir,['LinkedIn_Draft_' stamp '.md']),summary);
writeGitignore(root);
fprintf('\nResults: %s\nFigures: %s\nREADME: %s\n',outputDir,figureDir,readmePath);
fprintf('Original Step/Bias settings preserved; model file was not overwritten.\n');
if all(T.Status=="PASS")
    fprintf('All four scripted scenarios passed. Review the raw data and figures before publishing.\n');
else
    fprintf('One or more scenarios failed or errored. Review validation_summary.csv before publishing.\n');
end
end

function b = findSink(paths,aliases)
names = cellfun(@(p) get_param(p,'Name'),paths,'UniformOutput',false);
names = cellfun(@normalizeName,names,'UniformOutput',false);
for k=1:numel(aliases)
    idx = find(strcmp(names,normalizeName(aliases{k})));
    if numel(idx)==1, b=paths{idx}; return; end
    if numel(idx)>1
        error('Multiple blocks match "%s". Rename the duplicate before running.',aliases{k});
    end
end
error('Missing Scope/Display "%s". Verify its block name against the script.',aliases{1});
end

function s=normalizeName(s)
s=regexprep(lower(char(s)),'[^a-z0-9]','');
end

function p=sourcePort(b)
ph=get_param(b,'PortHandles');
assert(numel(ph.Inport)==1,'Expected single input for %s.',b);
line=get_param(ph.Inport(1),'Line');
assert(line~=-1,'Unconnected Scope/Display: %s',b);
p=get_param(line,'SrcPortHandle');
while isempty(p) || p==-1
    line=get_param(line,'LineParent');
    assert(~isempty(line) && line~=-1,'Cannot trace signal source for %s.',b);
    p=get_param(line,'SrcPortHandle');
end
assert(isscalar(p) && p~=-1,'Invalid signal source for %s.',b);
end

function restoreLogging(mdl,ports,old)
ok=true;
for k=1:numel(ports)
    try
        set_param(ports(k),'DataLoggingNameMode',old{k,2});
        set_param(ports(k),'DataLoggingName',old{k,3});
        set_param(ports(k),'DataLogging',old{k,1});
    catch err
        ok=false;
        warning('Could not restore one logging setting: %s',err.message);
    end
end
if ok
    try
        set_param(mdl,'Dirty','off');
    catch
        % Do not save the original model.
    end
end
end

function in=setStep(in,block,t,a,b)
in=setBlockParameter(in,block,'Time',num2str(t));
in=setBlockParameter(in,block,'Before',num2str(a));
in=setBlockParameter(in,block,'After',num2str(b));
in=setBlockParameter(in,block,'SampleTime','0');
end

function [t,y]=seriesData(ts)
assert(isa(ts,'timeseries'),'Expected numeric timeseries from signal logging.');
t=double(ts.Time(:)); a=double(ts.Data);
if isempty(t), y=[]; return; end
if ts.IsTimeFirst
    y=reshape(a,numel(t),[]);
else
    ord=[ndims(a),1:ndims(a)-1];
    y=reshape(permute(a,ord),numel(t),[]);
end
end

function r=emptyRow
r=struct('Test',"",'Status',"NOT RUN",'PeakCurrent_A',NaN, ...
    'FinalCurrent_A',NaN,'FinalCharge_Ah',NaN,'PeakTemp_C',NaN, ...
    'FinalFault',NaN,'SOH_Ready',NaN,'WeakestCell',NaN,'MinSOH_pct',NaN, ...
    'MaintenanceAlert',NaN,'InitialSOCSpread_pp',NaN,'FinalSOCSpread_pp',NaN, ...
    'Cell1Capacity_Ah',NaN,'Cell2Capacity_Ah',NaN,'Cell3Capacity_Ah',NaN,'Cell4Capacity_Ah',NaN, ...
    'Cell1SOH_pct',NaN,'Cell2SOH_pct',NaN,'Cell3SOH_pct',NaN,'Cell4SOH_pct',NaN,'Note',"");
end

function r=metrics(name,d)
r=emptyRow();
r.Test=string(name);
r.PeakCurrent_A=max(abs(d.current_A.y(:)));
r.FinalCurrent_A=d.current_A.y(end);
r.FinalCharge_Ah=d.charge_Ah.y(end);
r.PeakTemp_C=max(d.temperature_C.y(:));
r.FinalFault=d.protection.y(end);
r.SOH_Ready=d.ready.y(end);
r.WeakestCell=d.weakest.y(end);
r.MinSOH_pct=d.min_soh_pct.y(end);
r.MaintenanceAlert=d.maintenance.y(end);
r.InitialSOCSpread_pp=100*(max(d.soc.y(1,:))-min(d.soc.y(1,:)));
r.FinalSOCSpread_pp=100*(max(d.soc.y(end,:))-min(d.soc.y(end,:)));
for k=1:4
    r.(sprintf('Cell%dCapacity_Ah',k))=d.capacity_Ah.y(end,k);
    r.(sprintf('Cell%dSOH_pct',k))=d.soh_pct.y(end,k);
end
end

function [ok,note]=validateCase(name,d,r,stop)
fault=d.protection.y;
i=d.current_A;
tol=1e-3;
soc=d.soc.y;
endTol=0.2; % seconds; allow solver output rounding
checks={};
switch name
    case 'normal_soh'
        rest=(i.t>1 & i.t<119) | i.t>721;
        active=i.t>121 & i.t<719;
        checks={
            any(rest) && all(abs(i.y(rest))<tol),'rest current';
            any(active) && all(abs(i.y(active)-1)<tol),'1 A discharge';
            abs(r.FinalCharge_Ah-1/6)<0.002,'integrated charge';
            all(fault==0),'no protection trip';
            all(abs(d.bleed_A.y(:))<tol),'no discharge balancing';
            r.SOH_Ready==1,'SOH ready';
            all(abs(d.capacity_Ah.y(end,:)-[3 2.9 3 2.6])<0.03),'capacity estimates';
            all(abs(d.soh_pct.y(end,:)-[100 96.6667 100 86.6667])<0.6),'SOH estimates';
            r.WeakestCell==4 && r.MaintenanceAlert==1,'weak-cell maintenance alert'
            };
    case 'balancing'
        checks={
            all(abs(i.y+0.5)<tol),'constant charge current';
            all(fault==0),'no protection trip';
            all(abs(d.bleed_A.y(end,:)-[.08 .08 .08 0])<tol),'bleed current by cell';
            all(soc(end,:)>soc(1,:)),'cells gain SOC';
            r.FinalSOCSpread_pp<r.InitialSOCSpread_pp-0.2,'SOC spread decreases'
            };
    case 'overcurrent'
        pre=i.t>1 & i.t<119;
        after=i.t>120.3;
        checks={
            any(pre) && all(abs(i.y(pre)-1)<tol),'1 A before fault';
            r.PeakCurrent_A>=4.9,'5 A fault stimulus';
            any(after) && all(abs(i.y(after))<tol),'current remains cut off';
            r.FinalFault==1,'latched fault'
            };
    case 'thermal'
        after=i.t>0.3;
        checks={
            r.PeakTemp_C>=49.9,'50 C simulated ambient fault';
            r.FinalFault==1,'latched fault';
            any(after) && all(abs(i.y(after))<tol),'current remains cut off'
            };
end
checks(end+1,:)={i.t(end)>=stop-endTol,'simulation reaches stop time'};
passed=cellfun(@(x) isscalar(x)&&logical(x),checks(:,1));
ok=all(passed);
if ok
    note=sprintf('%d/%d checks passed',sum(passed),numel(passed));
else
    note=['Failed: ' strjoin(checks(~passed,2),'; ')];
end
end

function exportCasePlots(name,d,r,dirpath)
switch name
    case 'normal_soh'
        linePlot(d.soc,100,'SOC (%)','Cell SOC during discharge and rest', ...
            fullfile(dirpath,'03_Cell_SOC.png'),{'Cell 1','Cell 2','Cell 3','Cell 4'});
        linePlot(d.pack_voltage_V,1,'Voltage (V)','Pack voltage during discharge and rest', ...
            fullfile(dirpath,'04_Pack_Voltage.png'),{});
        linePlot(d.cell_voltage_V,1,'Voltage (V)','Individual terminal voltages', ...
            fullfile(dirpath,'04b_Individual_Cell_Voltage.png'),{'Cell 1','Cell 2','Cell 3','Cell 4'});
        linePlot(d.temperature_C,1,'Temperature (deg C)','Representative-cell thermal response', ...
            fullfile(dirpath,'07_Thermal_Response.png'),{});
        f=figure('Visible','off','Color','w','Position',[80 80 1000 630]);
        cl=onCleanup(@() close(f));
        tiledlayout(2,1,'TileSpacing','compact','Padding','compact');
        nexttile; bar(d.capacity_Ah.y(end,:),'FaceColor',[.13 .40 .68]); grid on;
        yline(3,'--','Nominal 3 Ah'); ylabel('Capacity (Ah)');
        xticks(1:4); title('Estimated cell capacities');
        nexttile; bar(d.soh_pct.y(end,:),'FaceColor',[.16 .55 .38]); grid on;
        yline(90,'--','Illustrative maintenance threshold');
        xlabel('Cell'); ylabel('SOH (%)'); xticks(1:4);
        title(sprintf('Weakest cell: %.0f | Ready: %.0f | Alert: %.0f',r.WeakestCell,r.SOH_Ready,r.MaintenanceAlert));
        exportgraphics(f,fullfile(dirpath,'08_SOH_Diagnostics.png'),'Resolution',300);
        clear cl
    case 'balancing'
        linePlot(d.bleed_A,1000,'Bleed current (mA)','Passive balancing during charging', ...
            fullfile(dirpath,'05_Cell_Balancing.png'),{'Cell 1','Cell 2','Cell 3','Cell 4'});
        linePlot(d.soc,100,'SOC (%)','Individual cell SOC with balancing', ...
            fullfile(dirpath,'05b_Balancing_SOC.png'),{'Cell 1','Cell 2','Cell 3','Cell 4'});
    case 'overcurrent'
        protectionPlot(d,'Overcurrent shutdown',fullfile(dirpath,'06_Fault_Protection.png'));
    case 'thermal'
        f=figure('Visible','off','Color','w','Position',[80 80 1000 620]);
        cl=onCleanup(@() close(f));
        tiledlayout(3,1,'TileSpacing','compact','Padding','compact');
        nexttile; plot(d.temperature_C.t,d.temperature_C.y,'LineWidth',1.4); grid on;
        yline(45,'--','Simulation threshold'); ylabel('Temp (deg C)');
        title('Thermal fault injection: simulated ambient 50 C');
        nexttile; plot(d.current_A.t,d.current_A.y,'LineWidth',1.4); grid on; ylabel('Current (A)');
        nexttile; stairs(d.protection.t,d.protection.y,'LineWidth',1.4); grid on;
        ylabel('Fault'); xlabel('Time (s)'); ylim([-.1 1.1]);
        exportgraphics(f,fullfile(dirpath,'09_Thermal_Shutdown.png'),'Resolution',300);
        clear cl
end
end

function linePlot(s,scale,units,heading,path,labels)
f=figure('Visible','off','Color','w','Position',[80 80 1000 560]);
c=onCleanup(@() close(f));
plot(s.t,s.y*scale,'LineWidth',1.5); grid on;
xlabel('Time (s)'); ylabel(units); title(heading);
if ~isempty(labels), legend(labels,'Location','best'); end
exportgraphics(f,path,'Resolution',300);
clear c
end

function protectionPlot(d,heading,path)
f=figure('Visible','off','Color','w','Position',[80 80 1000 640]);
c=onCleanup(@() close(f));
tiledlayout(3,1,'TileSpacing','compact','Padding','compact');
nexttile; plot(d.current_A.t,d.current_A.y,'LineWidth',1.4);
grid on; ylabel('Current (A)'); title(heading);
nexttile; plot(d.current_A.t,d.current_A.y,'LineWidth',1.4);
grid on; xlim([119.7 120.5]); ylabel('Current (A)'); title('Trip transient');
nexttile; stairs(d.protection.t,d.protection.y,'LineWidth',1.4);
grid on; ylabel('Fault'); xlabel('Time (s)'); ylim([-.1 1.1]);
exportgraphics(f,path,'Resolution',300);
clear c
end

function writeReadme(path,rows,stamp,root)
fid=fopen(path,'w'); assert(fid~=-1,'Cannot write README.');
c=onCleanup(@() fclose(fid));
figrel=['figures/validation_' stamp];
resrel=['results/validation_' stamp];
if strcmp(fileparts(path),fullfile(root,'docs'))
    figrel=['../' figrel]; resrel=['../' resrel]; archrel='../figures/';
else
    archrel='figures/';
end
fprintf(fid,'# 4S Li-ion BMS Diagnostics and Simulation\n\n');
fprintf(fid,'Roy Vanterpool | Electrical Engineering Portfolio\n\n');
fprintf(fid,['System-level MATLAB/Simulink study complementing my unbuilt 4-layer 4S BMS PCB design in Altium Designer. ' ...
    'The model represents four series-connected lithium-ion cells using assumed parameters and a two-RC equivalent circuit. ' ...
    'The work is simulation-only; no PCB fabrication, bench testing, or certification is claimed.\n\n']);
fprintf(fid,'## Implementation\n\n');
fprintf(fid,['- Coulomb-counted SOC and voltage-dependent open-circuit voltage.\n' ...
    '- Two RC polarization branches and ohmic voltage drop per cell.\n' ...
    '- Pack and per-cell voltage/SOC monitoring and imbalance detection.\n' ...
    '- Latched protection logic for voltage, current, and modeled temperature.\n' ...
    '- Simulated 80 mA passive balancing during charging.\n' ...
    '- Capacity/SOH estimation from integrated discharge and rested terminal voltage, using known initial SOC and the assumed OCV lookup.\n' ...
    '- Weakest-cell identification and illustrative 90%% maintenance threshold.\n\n']);
if isfile(fullfile(root,'figures','01_BMS_Architecture.png'))
    fprintf(fid,'![Model architecture](%s01_BMS_Architecture.png)\n\n',archrel);
end
fprintf(fid,'## Reproduce the tests\n\n');
if startsWith(figrel,'../'), scriptLink='../run_bms_validation.m'; else, scriptLink='run_bms_validation.m'; end
fprintf(fid,['Requires MATLAB/Simulink, originally built in R2025a without Simscape. ' ...
    'Save and open the pack model, then run [%s](%s). The runner uses temporary overrides ' ...
    'for test parameters and restores signal logging afterward.\n\n'], 'run_bms_validation.m',scriptLink);
fprintf(fid,'## Recorded validation results\n\nRun ID: %s\n\n',stamp);
fprintf(fid,'| Test | Status | Recorded checks |\n|---|---|---|\n');
for k=1:numel(rows)
    msg=replace(rows(k).Note,["|" newline],["/" " "]);
    fprintf(fid,'| %s | %s | %s |\n',char(rows(k).Test),char(rows(k).Status),char(msg));
end
n=rows(1); b=rows(2); o=rows(3); h=rows(4);
fprintf(fid,'\n| Recorded metric | Value |\n|---|---:|\n');
if n.Status=="PASS"
    fprintf(fid,'| Normal-test discharged charge (Ah) | %.5f |\n',n.FinalCharge_Ah);
    fprintf(fid,'| Weakest cell | %.0f |\n| Minimum SOH (%%) | %.3f |\n',n.WeakestCell,n.MinSOH_pct);
    for k=1:4
        fprintf(fid,'| Cell %d estimated capacity (Ah) | %.4f |\n',k,n.(sprintf('Cell%dCapacity_Ah',k)));
        fprintf(fid,'| Cell %d estimated SOH (%%) | %.3f |\n',k,n.(sprintf('Cell%dSOH_pct',k)));
    end
end
if b.Status=="PASS"
    fprintf(fid,'| Balancing initial SOC spread (percentage points) | %.3f |\n',b.InitialSOCSpread_pp);
    fprintf(fid,'| Balancing final SOC spread (percentage points) | %.3f |\n',b.FinalSOCSpread_pp);
end
if o.Status=="PASS", fprintf(fid,'| Overcurrent peak (A) | %.3f |\n| Overcurrent final current (A) | %.3f |\n',o.PeakCurrent_A,o.FinalCurrent_A); end
if h.Status=="PASS", fprintf(fid,'| Thermal test peak (deg C) | %.2f |\n| Thermal test final protection flag | %.0f |\n',h.PeakTemp_C,h.FinalFault); end
fprintf(fid,'\n[Raw validation summary and per-signal CSV files](%s/)\n\n',resrel);
fprintf(fid,'## Simulation figures\n\n');
if startsWith(figrel,'../'), base=fullfile(root,figrel(4:end)); else, base=fullfile(root,figrel); end
pngs=dir(fullfile(base,'*.png'));
for k=1:numel(pngs)
    fprintf(fid,'- [%s](%s/%s)\n',pngs(k).name,figrel,pngs(k).name);
end
fprintf(fid,['\n## Limitations\n\n' ...
    '- Assumed cell capacity, resistance, OCV and thermal parameters are not calibrated against physical measurements.\n' ...
    '- The thermal model represents one equivalent cell and does not include balancing-resistor heat or spatial gradients.\n' ...
    '- Capacity estimation requires a controlled discharge, known initial SOC, an OCV curve, and a sufficiently rested voltage measurement.\n' ...
    '- The capacity test uses simulated voltage and current; matching the assumed capacity is not independent hardware validation.\n' ...
    '- Cutoff is idealized; switching, contactor dynamics, hardware timing, and reset/recovery are not modeled in detail.\n' ...
    '- Separate voltage-limit fault injections and real-hardware validation are outside this four-test suite.\n']);
clear c
end

function writeLinkedIn(path,rows)
fid=fopen(path,'w'); assert(fid~=-1,'Cannot write LinkedIn draft.');
c=onCleanup(@() fclose(fid));
fprintf(fid,['Following my recent 4-layer, 4S lithium-ion BMS PCB design in Altium Designer, ' ...
    'I wanted to explore how the battery management algorithms behave at the system level before any hardware fabrication.\n\n' ...
    'I built a companion MATLAB/Simulink model with four series-connected equivalent-circuit cells, SOC and voltage monitoring, ' ...
    'passive balancing, latched protection, a representative thermal model, and capacity-based SOH diagnostics.\n\n']);
if all([rows.Status]=="PASS")
    fprintf(fid,['My four scripted simulation scenarios passed. In the normal discharge test, the model recorded %.4f Ah and identified Cell %.0f ' ...
        'as the weakest cell at %.2f%% estimated SOH. During charging, the balancing model reduced the SOC spread from %.2f to %.2f percentage points. ' ...
        'The overcurrent and simulated thermal tests verified current cutoff.\n\n'], ...
        rows(1).FinalCharge_Ah,rows(1).WeakestCell,rows(1).MinSOH_pct,rows(2).InitialSOCSpread_pp,rows(2).FinalSOCSpread_pp);
else
    fprintf(fid,['The automated validation suite is still under review. I am checking the recorded test results before making performance claims.\n\n']);
end
fprintf(fid,['This project connects circuit-level PCB design with model-based engineering and verification. ' ...
    'Both projects are design/simulation work; the board has not been fabricated, and the battery model uses assumed parameters rather than measured hardware data.\n\n' ...
    'GitHub: [insert repository link after publishing]\n\n' ...
    '#ElectricalEngineering #BatteryManagementSystem #MATLAB #Simulink #PCBDesign\n']);
clear c
end

function writeGitignore(root)
path=fullfile(root,'.gitignore');
if isfile(path), return; end
fid=fopen(path,'w'); assert(fid~=-1,'Cannot write .gitignore.');
c=onCleanup(@() fclose(fid));
fprintf(fid,'# MATLAB/Simulink generated files\nslprj/\n*.slxc\n*.asv\n*.autosave\n*.slx.original\n*.mex*\n.DS_Store\nThumbs.db\n');
clear c
end
