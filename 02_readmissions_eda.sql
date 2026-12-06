/* ============================================================================
PROJECT:      Hospital 30-Day Readmission Risk Analysis (Diabetes Cohort)
SCRIPT:       02_readmissions_eda.sql
AUTHOR:       Muhammad Usama (Healthcare Data Analyst | PharmD)
DATABASE:     MySQL 8.0+ (Requires 01_readmissions_data_cleaning.sql executed first)

OBJECTIVE:
Investigate clinical, operational, and pharmacotherapy drivers of 30-day hospital
readmissions across 101,766 diabetic encounters, establish CMS-compliant eligible
denominators, and build a pre-joined analytical view for Power BI reporting.

ANALYSIS SEQUENCE:
  Section 1: Discharge Disposition & CMS Denominator Exclusion Audit
  Section 2: Primary Diagnosis Risk vs. Hospital Volume (ICD-9 Categories)
  Section 3: Prior Healthcare Utilization ("Frequent Flyer" Dose-Response)
  Section 4: Glycemic Testing (HbA1c) & Insulin Titration Instability
  Section 5: Age Cohort Risk & Longitudinal Super-Utilizer Concentration
  Section 6: Power BI Semantic View Build (vw_readmissions_analytics)
============================================================================ */

USE hospital_readmissions;


-- ============================================================================
-- SECTION 1: DISCHARGE DISPOSITION & CMS DENOMINATOR EXCLUSION AUDIT
-- ============================================================================
-- Question: How do 30-day readmission rates vary by discharge destination, and
--           which encounters must be excluded from the denominator?
--
-- Findings:
--   * Home discharges (ID 1) account for the largest volume (60,234 encounters)
--     with a 9.30% 30-day readmission rate.
--   * Post-acute transfers carry sharp risk spikes: Skilled Nursing Facilities
--     (SNF, ID 3) jump to 14.66%, and short-term hospital transfers (ID 2) reach 16.07%.
--   * Clinical Denominator Catch: 2,423 encounters ended in Expired (IDs 11,19,20,21)
--     or Hospice (IDs 13,14). Because these patients are clinically ineligible for
--     readmission, excluding them raises the true readmission rate from 11.16% to 11.39%.

SELECT 
    d.discharge_disposition_id,
    d.description                              AS discharge_destination,
    COUNT(*)                                   AS total_encounters,
    SUM(f.readmitted_30d_flag)                 AS readmissions_30d,
    ROUND(AVG(f.readmitted_30d_flag) * 100, 2) AS readmission_30d_rate_pct
FROM diabetic_data_clean AS f
INNER JOIN dim_discharge_disposition AS d
    ON f.discharge_disposition_id = d.discharge_disposition_id
GROUP BY 
    d.discharge_disposition_id, 
    d.description
ORDER BY 
    total_encounters DESC;


-- ============================================================================
-- SECTION 2: PRIMARY DIAGNOSIS RISK VS. HOSPITAL VOLUME
-- ============================================================================
-- Question: Which primary organ-system diagnoses drive the highest readmission
--           rates versus the highest total bed/readmission volume?
--
-- Findings:
--   * Rate vs. Volume Contrast: External/Supplementary codes (aftercare/rehab)
--     show a 16.23% readmission rate and the longest stay (7.5 days), while
--     Diabetes is the highest-risk clinical disease group at 13.10%.
--   * Circulatory diagnoses represent 29.88% of all eligible admissions (29,681
--     encounters) and generate 3,469 readmissions—making cardiovascular care
--     transition the single largest volume opportunity.
--   * Note: 'Unknown' diagnosis has a 25.00% rate but only 20 encounters (0.02%).

SELECT 
    primary_diag_category,
    COUNT(*)                                           AS eligible_encounters,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pct_of_cohort,
    SUM(readmitted_30d_flag)                           AS readmissions_30d,
    ROUND(AVG(readmitted_30d_flag) * 100, 2)           AS readmission_30d_rate_pct,
    ROUND(AVG(time_in_hospital), 1)                    AS avg_los_days
FROM diabetic_data_clean
WHERE discharge_disposition_id NOT IN (11, 13, 14, 19, 20, 21)
GROUP BY primary_diag_category
ORDER BY readmission_30d_rate_pct DESC;


-- ============================================================================
-- SECTION 3: PRIOR HEALTHCARE UTILIZATION ("FREQUENT FLYER" EFFECT)
-- ============================================================================
-- Question: How strongly does prior healthcare utilization (outpatient + ED +
--           inpatient visits) predict 30-day readmission risk?
--
-- Findings:
--   * Clear stepwise dose-response curve across utilization tiers:
--       - 0 Prior Visits:   8.32% readmission rate (15.5 avg meds)
--       - 1–2 Prior Visits: 12.87% readmission rate (16.3 avg meds)
--       - 3–5 Prior Visits: 16.86% readmission rate (17.0 avg meds)
--       - 6+ Prior Visits:  26.04% readmission rate (17.7 avg meds) — >3x baseline risk.

SELECT 
    CASE 
        WHEN total_prior_visits = 0 THEN '0 Visits (First-Time / Low Utilizer)'
        WHEN total_prior_visits BETWEEN 1 AND 2 THEN '1–2 Prior Visits'
        WHEN total_prior_visits BETWEEN 3 AND 5 THEN '3–5 Prior Visits'
        ELSE '6+ Prior Visits (High Utilizer)'
    END                                        AS prior_utilization_tier,
    COUNT(*)                                   AS eligible_encounters,
    SUM(readmitted_30d_flag)                 AS readmissions_30d,
    ROUND(AVG(readmitted_30d_flag) * 100, 2) AS readmission_30d_rate_pct,
    ROUND(AVG(num_medications), 1)             AS avg_medications
FROM diabetic_data_clean
WHERE discharge_disposition_id NOT IN (11, 13, 14, 19, 20, 21)
GROUP BY prior_utilization_tier
ORDER BY readmission_30d_rate_pct ASC;


-- ============================================================================
-- SECTION 4: PHARMACOTHERAPY & GLYCEMIC CONTROL (PHARMACY ANALYTICS)
-- ============================================================================

-- 4A. Impact of Inpatient HbA1c Testing & Regimen Adjustment
-- Finding: Over 82,000 eligible encounters had no HbA1c ordered ('None'). Patients
--          whose therapy was changed without an HbA1c result ('None' + 'Ch') had a
--          12.47% readmission rate, compared to 9.29%–10.46% when HbA1c was tested.
SELECT 
    a1c_result,
    med_change,
    COUNT(*)                                   AS eligible_encounters,
    SUM(readmitted_30d_flag)                 AS readmissions_30d,
    ROUND(AVG(readmitted_30d_flag) * 100, 2) AS readmission_30d_rate_pct
FROM diabetic_data_clean
WHERE discharge_disposition_id NOT IN (11, 13, 14, 19, 20, 21)
GROUP BY a1c_result, med_change
ORDER BY a1c_result, med_change;

-- 4B. Insulin Titration Instability
-- Finding: Patients discharged after an insulin dose reduction ('Down': 14.22%) or
--          escalation ('Up': 13.33%) bounce back significantly more often than those
--          on steady insulin ('Steady': 11.37%) or no insulin ('No': 10.21%).
SELECT 
    insulin,
    COUNT(*)                                   AS eligible_encounters,
    SUM(readmitted_30d_flag)                 AS readmissions_30d,
    ROUND(AVG(readmitted_30d_flag) * 100, 2) AS readmission_30d_rate_pct,
    ROUND(AVG(num_active_diabetes_meds), 2)    AS avg_active_dm_meds
FROM diabetic_data_clean
WHERE discharge_disposition_id NOT IN (11, 13, 14, 19, 20, 21)
GROUP BY insulin
ORDER BY readmission_30d_rate_pct DESC;

-- ============================================================================
-- SECTION 5: DEMOGRAPHIC COHORT RISK & SUPER-UTILIZER CONCENTRATION
-- ============================================================================

-- 5A. Age Cohort Readmission Rate & Length of Stay Profile
-- Findings:
--   * Young Adult Spike: Patients aged [20-30) exhibit the highest 30-day readmission
--     rate of any age bracket at 14.31% (236 readmissions across 1,649 encounters),
--     likely reflecting Type 1 DKA instability and pediatric-to-adult care transition gaps.
--   * Geriatric Volume Driver: Cohorts aged [60-70), [70-80), and [80-90) account for
--     the highest absolute readmission burden (7,612 combined readmissions) and longest
--     average hospital stays (4.4–4.8 days).
SELECT 
    age_group,
    COUNT(*)                                   AS eligible_encounters,
    SUM(readmitted_30d_flag)                 AS readmissions_30d,
    ROUND(AVG(readmitted_30d_flag) * 100, 2) AS readmission_30d_rate_pct,
    ROUND(AVG(time_in_hospital), 1)            AS avg_los_days
FROM diabetic_data_clean
WHERE discharge_disposition_id NOT IN (11, 13, 14, 19, 20, 21)
GROUP BY age_group, age_midpoint
ORDER BY age_midpoint ASC;

-- 5B. Longitudinal Patient-Level Pareto Analysis (Repeat Super-Utilizers)
-- Finding: Just 8.75% of unique patients (6,123 repeat patients with 3+ admissions)
--          generate 52.32% of all 30-day hospital readmissions (5,919 of 11,314).
--          Targeting transitional care management at this high-frequency cohort
--          addresses over half of the hospital's total readmission volume.
WITH patient_summary AS (
    SELECT 
        patient_nbr,
        COUNT(*)                 AS total_stays,
        SUM(readmitted_30d_flag) AS total_30d_readmissions
    FROM diabetic_data_clean
    WHERE discharge_disposition_id NOT IN (11, 13, 14, 19, 20, 21)
    GROUP BY patient_nbr
)
SELECT 
    CASE 
        WHEN total_stays = 1 THEN '1 Stay (Single Encounter)'
        WHEN total_stays = 2 THEN '2 Stays'
        ELSE '3+ Stays (Repeat Super-Utilizer)'
    END                                                           AS patient_frequency_tier,
    COUNT(*)                                                      AS unique_patients,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2)            AS pct_of_patients,
    SUM(total_30d_readmissions)                                   AS total_30d_readmissions,
    ROUND(SUM(total_30d_readmissions) * 100.0 
          / SUM(SUM(total_30d_readmissions)) OVER (), 2)          AS pct_of_all_30d_readmissions
FROM patient_summary
GROUP BY patient_frequency_tier
ORDER BY unique_patients DESC;


-- ============================================================================
-- SECTION 6: POWER BI SEMANTIC VIEW BUILD (vw_readmissions_analytics)
-- ============================================================================
-- Purpose: Pre-joins Fact & Dimension tables, embeds CMS denominator eligibility
--          flags (is_eligible_discharge = 1), and standardizes risk tiers so Power BI
--          can connect directly to a single clean analytical view.
--
-- Verification Result:
--   * Eligible Discharges (1):   99,343 encounters | 11,314 readmissions (11.39% rate)
--   * Ineligible Discharges (0):  2,423 encounters |     43 readmissions ( 1.77% rate)

CREATE OR REPLACE VIEW vw_readmissions_analytics AS
SELECT 
    -- Identifiers
    f.encounter_id,
    f.patient_nbr,

    -- Readable Dimension Labels (Pre-Joined)
    at.description   AS admission_type,
    dd.description   AS discharge_disposition,
    asrc.description AS admission_source,

    -- CMS Denominator Eligibility Flag (Excludes Expired & Hospice: IDs 11,13,14,19,20,21)
    CASE 
        WHEN f.discharge_disposition_id IN (11, 13, 14, 19, 20, 21) THEN 0 
        ELSE 1 
    END AS is_eligible_discharge,

    -- Demographics & Administrative
    f.race,
    f.gender,
    f.age_group,
    f.age_midpoint,
    f.payer_code,
    f.medical_specialty,

    -- Hospital Utilization & Clinical Risk Tiers
    f.time_in_hospital,
    f.num_lab_procedures,
    f.num_procedures,
    f.num_medications,
    f.number_outpatient,
    f.number_emergency,
    f.number_inpatient,
    f.total_prior_visits,
    CASE 
        WHEN f.total_prior_visits = 0 THEN '0 Visits (Low)'
        WHEN f.total_prior_visits BETWEEN 1 AND 2 THEN '1–2 Visits (Moderate)'
        WHEN f.total_prior_visits BETWEEN 3 AND 5 THEN '3–5 Visits (High)'
        ELSE '6+ Visits (Very High)'
    END AS prior_utilization_tier,
    f.number_diagnoses,

    -- Diagnoses & Glycemic Labs
    f.diag_1,
    f.primary_diag_category,
    f.max_glu_serum,
    f.a1c_result,

    -- Key Medications & Regimen Complexity
    f.insulin,
    f.metformin,
    f.num_active_diabetes_meds,
    f.med_change,
    f.diabetes_med,

    -- Readmission Outcomes
    f.readmitted_status,
    f.readmitted_30d_flag,
    f.readmitted_any_flag
FROM diabetic_data_clean AS f
INNER JOIN dim_admission_type AS at
    ON f.admission_type_id = at.admission_type_id
INNER JOIN dim_discharge_disposition AS dd
    ON f.discharge_disposition_id = dd.discharge_disposition_id
INNER JOIN dim_admission_source AS asrc
    ON f.admission_source_id = asrc.admission_source_id;

-- Semantic View Reconciliation Check
SELECT 
    is_eligible_discharge,
    COUNT(*)                                   AS encounters,
    SUM(readmitted_30d_flag)                 AS readmissions_30d,
    ROUND(AVG(readmitted_30d_flag) * 100, 2) AS readmission_30d_rate_pct
FROM vw_readmissions_analytics
GROUP BY is_eligible_discharge;
