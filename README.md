# Hospital 30-Day Readmission Risk Analysis (Diabetes Cohort)

![Power BI](https://shields.io)
![MySQL](https://shields.io)
![Domain](https://shields.io)

## Executive Summary
Hospital 30-day readmissions drive avoidable clinical complications and financial penalties under value-based care benchmarks (such as CMS HRRP). In this end-to-end healthcare analytics project, I engineered a relational **MySQL Star Schema** and built an interactive **3-page Power BI executive dashboard** across **101,766 hospital encounters (71,518 unique patients)** from the UCI Diabetes 130-US Hospitals dataset.
* **Dataset Source:** [UCI Machine Learning Repository — Diabetes 130-US Hospitals (1999–2008)](https://uci.edu)


By combining SQL data engineering with clinical domain knowledge, this analysis identifies high-risk discharge pathways, glycemic management gaps, and repeat super-utilizer cohorts to guide targeted transitional care interventions.

---

## Key Clinical & Operational Findings

1. **CMS-Compliant Denominator Adjustment (`11.16%` Raw vs. `11.39%` Eligible):**
   * Profiling discharge dispositions revealed **2,423 encounters** ending in **Expired** (`IDs 11, 19, 20, 21`) or **Hospice** (`IDs 13, 14`). Excluding clinically ineligible discharges established an accurate denominator of **99,343 at-risk discharges** with **11,314 30-day readmissions (11.39%)**.
2. **Pareto Super-Utilizer Concentration (`8.75%` of Patients = `52.32%` of Readmissions):**
   * Longitudinal patient-level analysis (`patient_nbr`) showed that **6,123 repeat patients (3+ hospital stays)** represent just **8.75%** of unique patients yet generate **52.32% (5,919)** of all 30-day readmissions.
3. **Prior Utilization Dose-Response Curve (`3.1x` Risk Escalation):**
   * 30-day readmission rates climb sharply with prior healthcare utilization:
     * **0 Prior Visits:** `8.32%` (`15.5` avg medications)
     * **1–2 Prior Visits:** `12.87%` (`16.3` avg medications)
     * **3–5 Prior Visits:** `16.86%` (`17.0` avg medications)
     * **6+ Prior Visits:** `26.04%` (`17.7` avg medications)
4. **Inpatient HbA1c Testing & Insulin Titration Instability:**
   * Over **82,000 eligible encounters** had no HbA1c recorded (`None`). Patients whose diabetes therapy was modified without an HbA1c test had a **12.47%** readmission rate, compared to **9.29%–10.46%** when HbA1c was measured.
   * Patients discharged after an **insulin dose reduction (`Down`: `14.22%`)** or **escalation (`Up`: `13.33%`)** bounced back significantly more often than patients on steady insulin (`11.37%`) or no insulin (`10.21%`).
5. **Young Adult Spike vs. Geriatric Volume:**
   * While patients aged **`[60–90)`** drive the highest absolute readmission volume (`7,612` readmissions) and longest average length of stay (`4.4–4.8 days`), young adults aged **`[20–30)`** exhibit the **highest readmission rate of any age bracket (`14.31%`)**, pointing to Type 1 DKA instability and care-transition gaps.
6. **Diagnosis Rate vs. Volume Trade-Off:**
   * **Circulatory** diagnoses represent **29.88% (`29,681`)** of eligible encounters and generate **3,469 readmissions** (`11.69%`), whereas **Diabetes (`13.10%`)** and **External/Supplementary rehab codes (`16.23%`, `7.5 days` LOS)** carry the highest rate risk.

---

## Dashboard Preview

### 1. Executive Readmission Overview
*Tracks CMS-eligible discharges, 30-day readmission rate, average length of stay, and conditional risk thresholds (`>= 13%` highlighted) across primary diagnoses and discharge destinations.*

![Executive Overview](Executive%20Overview.png)

### 2. Clinical & Pharmacotherapy Drivers
*Evaluates readmission sensitivity across prior utilization tiers, insulin titration changes (`Down`, `Up`, `Steady`, `No`), and inpatient HbA1c testing vs. regimen adjustments.*

![Clinical & Pharmacy Drivers](Clinical%20&%20Pharmacy%20Drivers.png)

### 3. High-Risk Cohort & Patient Stratification
*Contrasts encounter volume against age-specific readmission spikes (`14.31%` in `[20-30)`) and ranks actionable high-risk patient profiles (`n >= 100`) for care coordination.*

![High Risk Cohort Analysis](High%20Risk%20Cohort%20Analysis.png)

---

## Data Engineering & Analytical Workflow

### Phase 1: ETL & Data Cleaning (`01_readmissions_data_cleaning.sql`)
* **Bulk Ingestion:** Loaded raw CSVs via server-side `LOAD DATA INFILE` into staging tables (`diabetic_data_raw`, `ids_mapping_raw`).
* **Missing Value Standardization & Pruning:** Converted `?` strings to SQL `NULL`s; dropped `weight` (`96.86%` missing) and zero-variance medications `examide` and `citoglipton` (`100%` `'No'`); imputed `Unknown` for missing categorical demographics.
* **Dimension Normalization:** Parsed the stacked `IDS_mapping.csv` file using `ROW_NUMBER()` window functions and CTEs into three primary-key-enforced lookup tables (`dim_admission_type`, `dim_discharge_disposition`, `dim_admission_source`), standardizing blank labels to `'Not Available'`.
* **Clinical Feature Engineering:**
  * Mapped 700+ raw ICD-9 codes (`diag_1`) into 10 standardized organ-system categories (`primary_diag_category`).
  * Engineered `total_prior_visits`, `age_midpoint`, `num_active_diabetes_meds` (across 21 active formulary agents), and binary outcome flags (`readmitted_30d_flag`).
* **Star Schema Integrity:** Enforced `FOREIGN KEY` constraints and created indexes on `patient_nbr`, `primary_diag_category`, and `readmitted_30d_flag`.

### Phase 2: Exploratory Data Analysis & Semantic View (`02_readmissions_eda.sql`)
* Executed cohort aggregations, multi-dimensional pharmacy cross-tabs, and patient-level Pareto window queries (`SUM(...) OVER ()`).
* Built `vw_readmissions_analytics` to pre-join fact and dimension tables and embed the `is_eligible_discharge` flag for Power BI.

### Phase 3: Power BI Data Modeling & DAX (`Readmissions Risk Analysis Report.pbix`)
* Built a dedicated `_Measures` folder containing CMS-filtered DAX KPIs (`Eligible Discharges`, `30-Day Readmissions`, `30-Day Readmission Rate`, `Avg Length of Stay`, `Unique Patients`).
* Designed a custom **Clinical Slate & Sage** palette with rule-based conditional formatting, dynamic slicers, and cross-page navigation buttons.

---

## Actionable Healthcare Recommendations
1. **Prioritize the 8.75% Super-Utilizer Cohort:** Deploy dedicated transitional care coordinators and 30-day post-discharge follow-ups for patients with **3+ prior visits**, addressing over **52%** of total readmission volume.
2. **Mandate Inpatient HbA1c Screening:** Require HbA1c order sets prior to modifying inpatient diabetes regimens to close the testing gap (`>82,000` untested encounters) and reduce blind titration bounce-backs (`12.47%` vs. `9.29%–10.46%`).
3. **Trigger 7-Day Pharmacist Follow-Ups on Insulin Changes:** Flag any patient discharged with an **insulin dose adjustment (`Down` or `Up`)** or **young adults (`[20–30)`)** for structured pharmacist medication reconciliation within 7 days of discharge.
4. **Strengthen Post-Acute SNF & Cardiovascular Handoffs:** Standardize discharge summaries and medication reconciliation protocols for **Skilled Nursing Facility (`14.66%`)** transfers and **Circulatory (`3,469` readmissions)** patients.

---

## Repository Structure
```text
├── 01_readmissions_data_cleaning.sql        # MySQL ETL, Star Schema & ICD-9 feature engineering
├── 02_readmissions_eda.sql                  # Clinical EDA queries & Power BI analytical view
├── Readmissions Risk Analysis Report.pbix   # Interactive 3-page Power BI Desktop report
├── Readmissions Risk Analysis Report.pdf    # Exported static PDF report
├── Executive Overview.png                   # Dashboard Page 1 screenshot
├── Clinical & Pharmacy Drivers.png          # Dashboard Page 2 screenshot
├── High Risk Cohort Analysis.png            # Dashboard Page 3 screenshot
└── README.md                                # Project documentation & clinical insights
```

---

## Author
**Muhammad Usama** — Healthcare Data Analyst | PharmD  
*Combining clinical pharmacy expertise with SQL and Power BI to turn hospital data into actionable patient care improvements.*  
GitHub: [@muhammad-usama-data](https://github.com)
