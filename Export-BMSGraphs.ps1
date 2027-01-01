# Export-BMSGraphs.ps1
# Uses recorded validation CSVs. Windows PowerShell 5.1 + .NET Framework only.
# Does not run MATLAB, change the SLX model, or create artificial measurements.
[CmdletBinding()]
param(
    [string]$ProjectRoot = (Join-Path $env:USERPROFILE 'Downloads\Engineering_Portfolio\RV-BMS-Diagnostics-01'),
    [string]$RunName = ''
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $ProjectRoot -PathType Container)) {
    throw "Project folder not found: $ProjectRoot. Use -ProjectRoot with the correct path."
}
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$resultRoot = Join-Path $ProjectRoot 'results'
if (-not (Test-Path -LiteralPath $resultRoot -PathType Container)) {
    throw "Cannot find the results directory: $resultRoot"
}
$required = @('normal_soh','balancing','overcurrent','thermal')
$run = $null
$candidates = Get-ChildItem -LiteralPath $resultRoot -Directory -Filter 'validation_*' |
    Sort-Object Name -Descending
foreach ($candidate in $candidates) {
    if ($RunName -and $candidate.Name -ne $RunName) { continue }
    $summaryFile = Join-Path $candidate.FullName 'validation_summary.csv'
    if (-not (Test-Path -LiteralPath $summaryFile -PathType Leaf)) { continue }
    $summary = @(Import-Csv -LiteralPath $summaryFile)
    $allPassed = $true
    foreach ($test in $required) {
        $row = @($summary | Where-Object { $_.Test -eq $test })
        if ($row.Count -ne 1 -or $row[0].Status -ne 'PASS') { $allPassed = $false; break }
    }
    if ($allPassed) { $run = $candidate; break }
}
if (-not $run) {
    throw 'No completed validation run containing all four PASS rows was found. Check validation_summary.csv.'
}
Write-Host "Using validated recordings: $($run.FullName)" -ForegroundColor Cyan
$outDir = Join-Path (Join-Path $ProjectRoot 'figures') $run.Name
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

Add-Type -AssemblyName System.Drawing
if (-not ('RV.BMS.Graphs' -as [type])) {
    $code = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;

namespace RV.BMS {
    public static class Graphs {
        const int W = 2000, H = 1150;
        static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
        static readonly Color Ink = Color.FromArgb(29,45,60);
        static readonly Color Muted = Color.FromArgb(83,101,119);
        static readonly Color Grid = Color.FromArgb(225,232,238);
        static readonly Color[] Palette = {
            Color.FromArgb(0,105,172), Color.FromArgb(213,130,0),
            Color.FromArgb(124,72,164), Color.FromArgb(0,137,105)
        };
        static readonly DashStyle[] Styles = {
            DashStyle.Solid, DashStyle.Dash, DashStyle.DashDot, DashStyle.Solid
        };
        sealed class Data {
            public double[] T;
            public double[][] Y;
        }
        static double Number(string s) {
            double v;
            return double.TryParse(s.Trim().Trim('"'), NumberStyles.Float, Inv, out v)
                ? v : Double.NaN;
        }
        static bool Finite(double v) { return !Double.IsNaN(v) && !Double.IsInfinity(v); }
        static Data Read(string file) {
            if (!File.Exists(file)) throw new FileNotFoundException("Missing recorded CSV", file);
            using (StreamReader r = new StreamReader(file)) {
                string header = r.ReadLine();
                if (String.IsNullOrWhiteSpace(header)) throw new InvalidDataException("Empty CSV: " + file);
                string[] names = header.TrimStart('\uFEFF').Split(',');
                if (names.Length < 2 || names[0].Trim('"') != "Time_s")
                    throw new InvalidDataException("Expected Time_s,Ch1,... header: " + file);
                List<double> t = new List<double>();
                List<double>[] ys = new List<double>[names.Length - 1];
                for (int j=0;j<ys.Length;j++) ys[j]=new List<double>();
                string line;
                while ((line=r.ReadLine())!=null) {
                    if (String.IsNullOrWhiteSpace(line)) continue;
                    string[] p=line.Split(',');
                    if (p.Length != names.Length)
                        throw new InvalidDataException("Unexpected CSV column count: " + file);
                    double ts=Number(p[0]);
                    if (!Finite(ts)) throw new InvalidDataException("Invalid sample time: " + file);
                    t.Add(ts);
                    for (int j=0;j<ys.Length;j++) ys[j].Add(Number(p[j+1]));
                }
                if (t.Count==0) throw new InvalidDataException("No recorded samples: " + file);
                Data d=new Data();
                d.T=t.ToArray(); d.Y=new double[ys.Length][];
                for(int j=0;j<ys.Length;j++) d.Y[j]=ys[j].ToArray();
                return d;
            }
        }
        static Bitmap Canvas() {
            Bitmap b=new Bitmap(W,H,PixelFormat.Format32bppArgb);
            b.SetResolution(300,300);
            return b;
        }
        static Graphics Setup(Bitmap b) {
            Graphics g=Graphics.FromImage(b);
            g.Clear(Color.White);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            return g;
        }
        static void Text(Graphics g,string text,float x,float y,float size,Color color,
                         bool bold=false,StringAlignment align=StringAlignment.Near) {
            using(Font f=new Font("Segoe UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel))
            using(Brush b=new SolidBrush(color))
            using(StringFormat sf=new StringFormat()) {
                sf.Alignment=align;
                sf.LineAlignment=StringAlignment.Near;
                g.DrawString(text,f,b,new PointF(x,y),sf);
            }
        }
        static void Rule(Graphics g,Color color,float x1,float y1,float x2,float y2,float width=1) {
            using(Pen p=new Pen(color,width)) g.DrawLine(p,x1,y1,x2,y2);
        }
        static void Header(Graphics g,string title,string subtitle) {
            using(Brush b=new SolidBrush(Color.FromArgb(0,105,172))) g.FillRectangle(b,0,0,W,14);
            Text(g,title,100,55,55,Ink,true);
            Text(g,subtitle,104,132,27,Muted);
        }
        static void Footer(Graphics g) {
            Rule(g,Grid,100,1058,1900,1058,2);
            Text(g,"ROY VANTERPOOL  |  4S BMS DIAGNOSTICS",100,1080,22,Muted,true);
            Text(g,"RECORDED SIMULATION DATA  -  NO HARDWARE VALIDATION",1900,1080,20,Muted,false,StringAlignment.Far);
        }
        static string Tick(double x) {
            if (Math.Abs(x)<1e-10) x=0;
            return x.ToString("0.###",Inv);
        }
        static float X(double x,double min,double max,RectangleF r) {
            return r.Left+(float)((x-min)/(max-min)*r.Width);
        }
        static float Y(double y,double min,double max,RectangleF r) {
            return r.Bottom-(float)((y-min)/(max-min)*r.Height);
        }
        static void DrawAxes(Graphics g,RectangleF r,double xmin,double xmax,double ymin,
                             double ymax,string xLabel,string yLabel,int xticks,int yticks) {
            for(int k=0;k<=xticks;k++) {
                double v=xmin+(xmax-xmin)*k/xticks;
                float x=X(v,xmin,xmax,r);
                Rule(g,Grid,x,r.Top,x,r.Bottom,1.5f);
                Text(g,Tick(v),x,r.Bottom+15,24,Muted,false,StringAlignment.Center);
            }
            for(int k=0;k<=yticks;k++) {
                double v=ymin+(ymax-ymin)*k/yticks;
                float y=Y(v,ymin,ymax,r);
                Rule(g,Grid,r.Left,y,r.Right,y,1.5f);
                Text(g,Tick(v),r.Left-16,y-16,24,Muted,false,StringAlignment.Far);
            }
            Rule(g,Ink,r.Left,r.Bottom,r.Right,r.Bottom,2.5f);
            Rule(g,Ink,r.Left,r.Top,r.Left,r.Bottom,2.5f);
            Text(g,xLabel,r.Left+r.Width/2,r.Bottom+60,29,Ink,true,StringAlignment.Center);
            // Horizontal unit label preserves readability on a small screen.
            Text(g,yLabel,r.Left,r.Top-45,29,Ink,true);
        }
        static void Range(Data d,double scale,double xmin,double xmax,double threshold,
                          out double ymin,out double ymax) {
            ymin=Double.PositiveInfinity; ymax=Double.NegativeInfinity;
            for(int j=0;j<d.Y.Length;j++) {
                for(int i=0;i<d.T.Length;i++) {
                    double v=d.Y[j][i]*scale;
                    if(d.T[i]<xmin||d.T[i]>xmax||!Finite(v)) continue;
                    ymin=Math.Min(ymin,v); ymax=Math.Max(ymax,v);
                }
            }
            if(Finite(threshold)) { ymin=Math.Min(ymin,threshold); ymax=Math.Max(ymax,threshold); }
            if(!Finite(ymin)||!Finite(ymax)) throw new InvalidDataException("No finite samples within chart range.");
            double span=ymax-ymin;
            double pad=Math.Max(span*.09,Math.Max(Math.Abs(ymax)*.001,.002));
            ymin-=pad; ymax+=pad;
            // Round bounds to suitable engineering steps, retain actual extreme values.
            double raw=(ymax-ymin)/5;
            double mag=Math.Pow(10,Math.Floor(Math.Log10(raw)));
            double[] choices={1,2,2.5,5,10};
            double nice=10*mag;
            foreach(double c in choices) if(c*mag>=raw) {nice=c*mag;break;}
            ymin=Math.Floor(ymin/nice)*nice;
            ymax=Math.Ceiling(ymax/nice)*nice;
            if(ymin==ymax) ymax=ymin+nice;
        }
        static void Legend(Graphics g,string[] labels, bool threshold,string thresholdLabel) {
            int count=labels.Length+(threshold?1:0);
            float slot=1800f/Math.Max(1,count);
            for(int j=0;j<labels.Length;j++) {
                float xx=100+j*slot;
                using(Pen p=new Pen(Palette[j%Palette.Length],6)) {
                    p.DashStyle=Styles[j%Styles.Length];
                    g.DrawLine(p,xx,1000,xx+52,1000);
                }
                Text(g,labels[j],xx+67,980,25,Ink);
            }
            if(threshold) {
                float xx=100+labels.Length*slot;
                using(Pen p=new Pen(Color.FromArgb(192,65,51),4)) {
                    p.DashStyle=DashStyle.Dash;
                    g.DrawLine(p,xx,1000,xx+52,1000);
                }
                Text(g,thresholdLabel,xx+67,980,25,Ink);
            }
        }
        public static void Line(string input,string output,string title,string subtitle,string unit,
                                string[] labels,double scale,double xmin,double xmax,bool step,
                                double threshold,string thresholdLabel) {
            Data d=Read(input);
            if(d.Y.Length!=labels.Length)
                throw new InvalidDataException("Channel count does not match labels: "+input);
            if(!Finite(xmin)) xmin=d.T[0];
            if(!Finite(xmax)) xmax=d.T[d.T.Length-1];
            if(xmax<=xmin) throw new InvalidDataException("Invalid time range: "+input);
            double ymin,ymax; Range(d,scale,xmin,xmax,threshold,out ymin,out ymax);
            RectangleF r=new RectangleF(180,240,1720,610);
            using(Bitmap b=Canvas()) using(Graphics g=Setup(b)) {
                Header(g,title,subtitle);
                DrawAxes(g,r,xmin,xmax,ymin,ymax,"Time (s)",unit,5,5);
                GraphicsState saved=g.Save();
                g.SetClip(r);
                if(Finite(threshold)) {
                    using(Pen p=new Pen(Color.FromArgb(192,65,51),4)) {
                        p.DashStyle=DashStyle.Dash;
                        float yy=Y(threshold,ymin,ymax,r);
                        g.DrawLine(p,r.Left,yy,r.Right,yy);
                    }
                }
                // Draw series from the original sample times; no smoothing/resampling.
                for(int j=0;j<d.Y.Length;j++) {
                    using(Pen p=new Pen(Palette[j%Palette.Length],4.5f)) {
                        p.DashStyle=Styles[j%Styles.Length];
                        p.LineJoin=LineJoin.Round;
                        List<PointF> pts=new List<PointF>();
                        double previous=Double.NaN;
                        for(int i=0;i<d.T.Length;i++) {
                            double t=d.T[i], v=d.Y[j][i]*scale;
                            if(t<xmin && (i+1>=d.T.Length || d.T[i+1]<xmin)) continue;
                            if(t>xmax && (i==0 || d.T[i-1]>xmax)) break;
                            if(!Finite(v)) {
                                if(pts.Count>1) g.DrawLines(p,pts.ToArray());
                                pts.Clear(); previous=Double.NaN; continue;
                            }
                            // Clip large off-window X values to a bounded neighbor.
                            float px=X(t,xmin,xmax,r), py=Y(v,ymin,ymax,r);
                            if(step && Finite(previous) && pts.Count>0)
                                pts.Add(new PointF(px,Y(previous,ymin,ymax,r)));
                            pts.Add(new PointF(px,py)); previous=v;
                        }
                        if(pts.Count>1) g.DrawLines(p,pts.ToArray());
                        else if(pts.Count==1)
                            using(Brush dot=new SolidBrush(p.Color))
                                g.FillEllipse(dot,pts[0].X-4,pts[0].Y-4,8,8);
                    }
                }
                g.Restore(saved);
                Legend(g,labels,Finite(threshold),thresholdLabel);
                Footer(g);
                b.Save(output,ImageFormat.Png);
            }
        }
        static double[] FinalValues(string file) {
            Data d=Read(file);
            if(d.Y.Length!=4) throw new InvalidDataException("Expected 4 cells: "+file);
            double[] x=new double[4];
            for(int j=0;j<4;j++) {
                x[j]=d.Y[j][d.Y[j].Length-1];
                if(!Finite(x[j])||x[j]<0) throw new InvalidDataException("Final diagnostic not valid: "+file);
            }
            return x;
        }
        static void BarPanel(Graphics g,RectangleF r,double[] values,string unit,double reference,
                             string referenceText,int weakest) {
            double maximum=reference;
            foreach(double x in values) maximum=Math.Max(maximum,x);
            maximum*=1.18;
            for(int i=0;i<=5;i++) {
                double val=maximum*i/5;
                float yy=Y(val,0,maximum,r);
                Rule(g,Grid,r.Left,yy,r.Right,yy,1.5f);
                Text(g,Tick(val),r.Left-14,yy-16,24,Muted,false,StringAlignment.Far);
            }
            Text(g,unit,r.Left,r.Top-45,29,Ink,true);
            Rule(g,Ink,r.Left,r.Bottom,r.Right,r.Bottom,2);
            float slot=r.Width/4;
            for(int j=0;j<4;j++) {
                float xx=r.Left+slot*(j+.5f), yy=Y(values[j],0,maximum,r);
                using(Brush brush=new SolidBrush(j==weakest?Color.FromArgb(201,119,0):Color.FromArgb(0,105,172)))
                    g.FillRectangle(brush,xx-slot*.27f,yy,slot*.54f,r.Bottom-yy);
                Text(g,values[j].ToString("0.000",Inv),xx,yy-40,26,Ink,true,StringAlignment.Center);
                Text(g,"Cell "+(j+1),xx,r.Bottom+16,25,Ink,false,StringAlignment.Center);
            }
            float refY=Y(reference,0,maximum,r);
            using(Pen p=new Pen(Color.FromArgb(98,105,118),3)) {
                p.DashStyle=DashStyle.Dash;
                g.DrawLine(p,r.Left,refY,r.Right,refY);
            }
            Text(g,referenceText,r.Left+r.Width/2,r.Bottom+65,23,Muted,false,StringAlignment.Center);
        }
        public static void Diagnostics(string capacityCsv,string sohCsv,string output) {
            double[] cap=FinalValues(capacityCsv), soh=FinalValues(sohCsv);
            int weak=0;
            for(int j=1;j<4;j++) if(soh[j]<soh[weak]) weak=j;
            using(Bitmap b=Canvas()) using(Graphics g=Setup(b)) {
                Header(g,"Cell capacity and state of health",
                    "Controlled discharge and rested-voltage estimation | weakest: Cell "+(weak+1)+
                     " at "+soh[weak].ToString("0.000",Inv)+"% SOH");
                BarPanel(g,new RectangleF(170,260,770,555),cap,"Estimated capacity (Ah)",3.0,
                    "Dashed line: assumed nominal capacity, 3 Ah",weak);
                BarPanel(g,new RectangleF(1100,260,800,555),soh,"Estimated SOH (%)",90.0,
                    "Dashed line: illustrative maintenance threshold, 90%",weak);
                Text(g,"Orange highlights the weakest cell. Estimates use the assumed OCV calibration curve.",100,980,24,Muted);
                Footer(g);
                b.Save(output,ImageFormat.Png);
            }
        }
    }
}
'@
    Add-Type -TypeDefinition $code -Language CSharp -ReferencedAssemblies @(
        'System.dll','System.Core.dll','System.Drawing.dll'
    )
}

$nan = [double]::NaN
function Export-Line {
    param(
        [string]$Case, [string]$Signal, [string]$Filename,
        [string]$Title, [string]$Subtitle, [string]$Unit,
        [string[]]$Labels,
        [double]$Scale = 1,
        [double]$XMin = [double]::NaN, [double]$XMax = [double]::NaN,
        [switch]$Step,
        [double]$Threshold = [double]::NaN, [string]$ThresholdLabel = ''
    )
    $inputFile = Join-Path (Join-Path $run.FullName $Case) ($Signal + '.csv')
    $outputFile = Join-Path $outDir $Filename
    [RV.BMS.Graphs]::Line($inputFile,$outputFile,$Title,$Subtitle,$Unit,$Labels,
        $Scale,$XMin,$XMax,[bool]$Step,$Threshold,$ThresholdLabel)
    Write-Host "Created $Filename" -ForegroundColor Green
}
$cells = @('Cell 1','Cell 2','Cell 3','Cell 4')
Export-Line -Case normal_soh -Signal soc -Filename '03_Cell_SOC.png' `
    -Title 'Individual cell state of charge' -Subtitle 'Controlled 1 A discharge and voltage relaxation' `
    -Unit 'SOC (%)' -Labels $cells -Scale 100
Export-Line -Case normal_soh -Signal pack_voltage_V -Filename '04_Pack_Voltage.png' `
    -Title '4S pack terminal voltage' -Subtitle 'Rest, controlled discharge, and voltage recovery' `
    -Unit 'Pack voltage (V)' -Labels @('Pack voltage')
Export-Line -Case normal_soh -Signal cell_voltage_V -Filename '04b_Individual_Cell_Voltage.png' `
    -Title 'Individual cell terminal voltages' -Subtitle 'Four series cell signals across the controlled discharge' `
    -Unit 'Terminal voltage (V)' -Labels $cells
Export-Line -Case normal_soh -Signal voltage_spread_V -Filename '04c_Voltage_Imbalance.png' `
    -Title 'Cell voltage spread' -Subtitle 'Maximum minus minimum terminal voltage' `
    -Unit 'Voltage difference (mV)' -Labels @('Voltage spread') -Scale 1000 `
    -Threshold 50 -ThresholdLabel 'Imbalance threshold'
Export-Line -Case balancing -Signal bleed_A -Filename '05_Cell_Balancing.png' `
    -Title 'Passive balancing current' -Subtitle 'Charging scenario; overlapping high-cell traces may coincide' `
    -Unit 'Bleed current (mA)' -Labels $cells -Scale 1000 -Step
Export-Line -Case balancing -Signal soc -Filename '05b_Balancing_SOC.png' `
    -Title 'Cell SOC during passive balancing' -Subtitle 'Different model capacities and shared charging demand' `
    -Unit 'SOC (%)' -Labels $cells -Scale 100
Export-Line -Case overcurrent -Signal current_A -Filename '06_Fault_Protection.png' `
    -Title 'Overcurrent protection and cutoff' -Subtitle 'Recorded pack current throughout the simulated fault scenario' `
    -Unit 'Pack current (A)' -Labels @('Actual pack current') -Step `
    -Threshold 4 -ThresholdLabel 'Current threshold'
Export-Line -Case overcurrent -Signal current_A -Filename '06b_Overcurrent_Trip_Detail.png' `
    -Title 'Overcurrent trip detail' -Subtitle 'Zoomed view of the original recorded samples near the 120 s stimulus' `
    -Unit 'Pack current (A)' -Labels @('Actual pack current') -Step `
    -XMin 119.7 -XMax 120.5 -Threshold 4 -ThresholdLabel 'Current threshold'
Export-Line -Case overcurrent -Signal protection -Filename '06c_Protection_Latch.png' `
    -Title 'Latched protection flag' -Subtitle 'Fault status remains asserted after the overcurrent event' `
    -Unit 'Fault flag (0/1)' -Labels @('Protection fault') -Step
Export-Line -Case normal_soh -Signal temperature_C -Filename '07_Thermal_Response.png' `
    -Title 'Representative cell thermal response' -Subtitle 'Lumped thermal simulation during normal discharge' `
    -Unit 'Temperature (deg C)' -Labels @('Cell temperature')

$normalDir = Join-Path $run.FullName 'normal_soh'
[RV.BMS.Graphs]::Diagnostics(
    (Join-Path $normalDir 'capacity_Ah.csv'),
    (Join-Path $normalDir 'soh_pct.csv'),
    (Join-Path $outDir '08_SOH_Diagnostics.png')
)
Write-Host 'Created 08_SOH_Diagnostics.png' -ForegroundColor Green

Export-Line -Case thermal -Signal temperature_C -Filename '09_Thermal_Shutdown.png' `
    -Title 'Simulated thermal fault injection' -Subtitle '50 deg C ambient condition in the model; no physical heating test' `
    -Unit 'Temperature (deg C)' -Labels @('Cell temperature') `
    -Threshold 45 -ThresholdLabel 'Thermal threshold'
Export-Line -Case thermal -Signal current_A -Filename '09b_Thermal_Current_Cutoff.png' `
    -Title 'Current cutoff during thermal fault' -Subtitle 'Actual modeled current after thermal protection is triggered' `
    -Unit 'Pack current (A)' -Labels @('Actual pack current') -Step
Export-Line -Case thermal -Signal protection -Filename '09c_Thermal_Protection_Flag.png' `
    -Title 'Thermal protection latch' -Subtitle 'Latched protection during simulated overtemperature condition' `
    -Unit 'Fault flag (0/1)' -Labels @('Protection fault') -Step

Write-Host ''
Write-Host "Finished. Figures: $outDir" -ForegroundColor Cyan
Get-ChildItem -LiteralPath $outDir -Filter '*.png' | Select-Object Name,Length
Invoke-Item -LiteralPath $outDir
