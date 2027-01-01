# 4S Li-ion BMS Diagnostics and Simulation

Roy Vanterpool | Electrical Engineering Portfolio

System-level MATLAB/Simulink study complementing my unbuilt 4-layer 4S BMS PCB design in Altium Designer. The model represents four series-connected lithium-ion cells using assumed parameters and a two-RC equivalent circuit. The work is simulation-only; no PCB fabrication, bench testing, or certification is claimed.

## Implementation

- Coulomb-counted SOC and voltage-dependent open-circuit voltage.
- Two RC polarization branches and ohmic voltage drop per cell.
- Pack and per-cell voltage/SOC monitoring and imbalance detection.
- Latched protection logic for voltage, current, and modeled temperature.
- Simulated 80 mA passive balancing during charging.
- Capacity/SOH estimation from integrated discharge and rested terminal voltage, using known initial SOC and the assumed OCV lookup.
- Weakest-cell identification and illustrative 90% maintenance threshold.

![Model architecture](figures/01_BMS_Architecture.png)

## Reproduce the tests

Requires MATLAB/Simulink, originally built in R2025a without Simscape. Save and open the pack model, then run [run_bms_validation.m](run_bms_validation.m). The runner uses temporary overrides for test parameters and restores signal logging afterward.

## Recorded validation results

Run ID: 20261223_041141_758

| Test | Status | Recorded checks |
|---|---|---|
| normal_soh | PASS | 10/10 checks passed |
| balancing | PASS | 6/6 checks passed |
| overcurrent | PASS | 5/5 checks passed |
| thermal | PASS | 4/4 checks passed |

| Recorded metric | Value |
|---|---:|
| Normal-test discharged charge (Ah) | 0.16667 |
| Weakest cell | 4 |
| Minimum SOH (%) | 86.652 |
| Cell 1 estimated capacity (Ah) | 2.9994 |
| Cell 1 estimated SOH (%) | 99.980 |
| Cell 2 estimated capacity (Ah) | 2.8994 |
| Cell 2 estimated SOH (%) | 96.648 |
| Cell 3 estimated capacity (Ah) | 2.9994 |
| Cell 3 estimated SOH (%) | 99.980 |
| Cell 4 estimated capacity (Ah) | 2.5995 |
| Cell 4 estimated SOH (%) | 86.652 |
| Balancing initial SOC spread (percentage points) | 7.000 |
| Balancing final SOC spread (percentage points) | 6.478 |
| Overcurrent peak (A) | 5.000 |
| Overcurrent final current (A) | 0.000 |
| Thermal test peak (deg C) | 50.00 |
| Thermal test final protection flag | 1 |

[Raw validation summary and per-signal CSV files](results/validation_20261223_041141_758/)

## Simulation figures

### Selected results

#### Cell State of Charge

![Cell State of Charge](figures/validation/03_Cell_SOC.png)

#### Cell Voltage Imbalance

![Cell Voltage Imbalance](figures/validation/04c_Voltage_Imbalance.png)

#### Cell Balancing

![Cell Balancing](figures/validation/05_Cell_Balancing.png)

#### Overcurrent Protection

![Overcurrent Protection](figures/validation/06b_Overcurrent_Trip_Detail.png)

#### State of Health Diagnostics

![State of Health Diagnostics](figures/validation/08_SOH_Diagnostics.png)

#### Thermal Current Cutoff

![Thermal Current Cutoff](figures/validation/09b_Thermal_Current_Cutoff.png)

### Full figure set


- [Cell State of Charge](figures/validation_20261223_041141_758/03_Cell_SOC.png)
- [04_Pack_Voltage.png](figures/validation_20261223_041141_758/04_Pack_Voltage.png)
- [04b_Individual_Cell_Voltage.png](figures/validation_20261223_041141_758/04b_Individual_Cell_Voltage.png)
- [Cell Voltage Imbalance](figures/validation_20261223_041141_758/04c_Voltage_Imbalance.png)
- [Cell Balancing](figures/validation_20261223_041141_758/05_Cell_Balancing.png)
- [05b_Balancing_SOC.png](figures/validation_20261223_041141_758/05b_Balancing_SOC.png)
- [06_Fault_Protection.png](figures/validation_20261223_041141_758/06_Fault_Protection.png)
- [Overcurrent Protection](figures/validation_20261223_041141_758/06b_Overcurrent_Trip_Detail.png)
- [06c_Protection_Latch.png](figures/validation_20261223_041141_758/06c_Protection_Latch.png)
- [07_Thermal_Response.png](figures/validation_20261223_041141_758/07_Thermal_Response.png)
- [State of Health Diagnostics](figures/validation_20261223_041141_758/08_SOH_Diagnostics.png)
- [09_Thermal_Shutdown.png](figures/validation_20261223_041141_758/09_Thermal_Shutdown.png)
- [Thermal Current Cutoff](figures/validation_20261223_041141_758/09b_Thermal_Current_Cutoff.png)
- [09c_Thermal_Protection_Flag.png](figures/validation_20261223_041141_758/09c_Thermal_Protection_Flag.png)


## Limitations

- Assumed cell capacity, resistance, OCV and thermal parameters are not calibrated against physical measurements.
- The thermal model represents one equivalent cell and does not include balancing-resistor heat or spatial gradients.
- Capacity estimation requires a controlled discharge, known initial SOC, an OCV curve, and a sufficiently rested voltage measurement.
- The capacity test uses simulated voltage and current; matching the assumed capacity is not independent hardware validation.
- Cutoff is idealized; switching, contactor dynamics, hardware timing, and reset/recovery are not modeled in detail.
- Separate voltage-limit fault injections and real-hardware validation are outside this four-test suite.

