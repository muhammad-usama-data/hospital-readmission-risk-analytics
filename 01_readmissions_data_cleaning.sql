/* ============================================================================
PROJECT:      Hospital 30-Day Readmission Risk Analysis (Diabetes Cohort)
SCRIPT:       01_readmissions_data_cleaning.sql
AUTHOR:       Muhammad Usama (Healthcare Data Analyst | PharmD)
DATABASE:     MySQL 8.0+
DATA SOURCE:  UCI Machine Learning Repository — Diabetes 130-US Hospitals (1999–2008)

EXECUTIVE SUMMARY & PIPELINE ARCHITECTURE:
This ETL script ingests raw hospital encounter records (101,766 encounters across 
71,518 unique patients) and lookup codes, profiles data quality issues, normalizes 
stacked lookup tables into a 3-table Star Schema, engineers clinical features 
(ICD-9 organ-system grouping, prior utilization score, active diabetes therapy count), 
and enforces referential integrity via Primary/Foreign Keys and Indexes.

PIPELINE PHASES:
  Phase 1: Database & Raw Staging Ingestion (Bypassing Workbench Wizard limits)
  Phase 2: Missing Value Standardization ('?' -> NULL) & Data Quality Profiling
  Phase 3: Dimension Modeling (Splitting stacked IDS_mapping into 3 lookup tables)
  Phase 4: Clinical Feature Engineering & Clean Fact Table Build
  Phase 5: Star Schema Constraints (Foreign Keys & Indexes) & Final QA Checks
============================================================================ */


-- ============================================================================
-- PHASE 1: DATABASE & RAW STAGING INGESTION
-- ============================================================================
-- Engineering Note: MySQL Workbench's Table Data Import Wizard repeatedly timed out 
-- and failed on 101k+ rows. Switched to bulk server-side ingestion via LOAD DATA 
-- INFILE into all-VARCHAR staging tables to prevent silent truncation or cast errors.

DROP DATABASE IF EXISTS hospital_readmissions;
CREATE DATABASE hospital_readmissions;
USE hospital_readmissions;

DROP TABLE IF EXISTS diabetic_data_raw;
CREATE TABLE diabetic_data_raw (
    `encounter_id`             VARCHAR(100),
    `patient_nbr`              VARCHAR(100),
    `race`                     VARCHAR(100),
    `gender`                   VARCHAR(100),
    `age`                      VARCHAR(100),
    `weight`                   VARCHAR(100),
    `admission_type_id`        VARCHAR(100),
    `discharge_disposition_id` VARCHAR(100),
    `admission_source_id`      VARCHAR(100),
    `time_in_hospital`         VARCHAR(100),
    `payer_code`               VARCHAR(100),
    `medical_specialty`        VARCHAR(100),
    `num_lab_procedures`       VARCHAR(100),
    `num_procedures`           VARCHAR(100),
    `num_medications`          VARCHAR(100),
    `number_outpatient`        VARCHAR(100),
    `number_emergency`         VARCHAR(100),
    `number_inpatient`         VARCHAR(100),
    `diag_1`                   VARCHAR(100),
    `diag_2`                   VARCHAR(100),
    `diag_3`                   VARCHAR(100),
    `number_diagnoses`         VARCHAR(100),
    `max_glu_serum`            VARCHAR(100),
    `A1Cresult`                VARCHAR(100),
    `metformin`                VARCHAR(100),
    `repaglinide`              VARCHAR(100),
    `nateglinide`              VARCHAR(100),
    `chlorpropamide`           VARCHAR(100),
    `glimepiride`              VARCHAR(100),
    `acetohexamide`            VARCHAR(100),
    `glipizide`                VARCHAR(100),
    `glyburide`                VARCHAR(100),
    `tolbutamide`              VARCHAR(100),
    `pioglitazone`             VARCHAR(100),
    `rosiglitazone`            VARCHAR(100),
    `acarbose`                 VARCHAR(100),
    `miglitol`                 VARCHAR(100),
    `troglitazone`             VARCHAR(100),
    `tolazamide`               VARCHAR(100),
    `examide`                  VARCHAR(100),
    `citoglipton`              VARCHAR(100),
    `insulin`                  VARCHAR(100),
    `glyburide-metformin`      VARCHAR(100),
    `glipizide-metformin`      VARCHAR(100),
    `glimepiride-pioglitazone` VARCHAR(100),
    `metformin-rosiglitazone`  VARCHAR(100),
    `metformin-pioglitazone`   VARCHAR(100),
    `change`                   VARCHAR(100),
    `diabetesMed`              VARCHAR(100),
    `readmitted`               VARCHAR(100)
);

DROP TABLE IF EXISTS ids_mapping_raw;
CREATE TABLE ids_mapping_raw (
    `admission_type_id` VARCHAR(100),
    `description`       VARCHAR(255)
);

-- Bulk Load Raw Encounter Data
TRUNCATE TABLE diabetic_data_raw;
LOAD DATA INFILE 'C:/ProgramData/MySQL/MySQL Server 8.0/Uploads/diabetic_data.csv'
INTO TABLE diabetic_data_raw
FIELDS TERMINATED BY ','
OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES;

-- Bulk Load Raw ID Mapping File
TRUNCATE TABLE ids_mapping_raw;
LOAD DATA INFILE 'C:/ProgramData/MySQL/MySQL Server 8.0/Uploads/IDS_mapping.csv'
INTO TABLE ids_mapping_raw
FIELDS TERMINATED BY ','
OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES;

-- Ingestion Audit Check
-- Finding: 101,766 encounter rows and 67 mapping rows loaded cleanly.
SELECT 'diabetic_data_raw' AS table_name, COUNT(*) AS rows_loaded FROM diabetic_data_raw
UNION ALL
SELECT 'ids_mapping_raw', COUNT(*) FROM ids_mapping_raw;


-- ============================================================================
-- PHASE 2: MISSING VALUE STANDARDIZATION & DATA QUALITY PROFILING
-- ============================================================================
-- Finding 1: Source EHR export encodes missing values as '?' strings instead of SQL NULLs.
-- Action: Convert '?' placeholders to true NULLs across all affected columns.

SET SQL_SAFE_UPDATES = 0;

UPDATE diabetic_data_raw
SET 
    race              = NULLIF(TRIM(race), '?'),
    weight            = NULLIF(TRIM(weight), '?'),
    payer_code        = NULLIF(TRIM(payer_code), '?'),
    medical_specialty = NULLIF(TRIM(medical_specialty), '?'),
    diag_1            = NULLIF(TRIM(diag_1), '?'),
    diag_2            = NULLIF(TRIM(diag_2), '?'),
    diag_3            = NULLIF(TRIM(diag_3), '?');

SET SQL_SAFE_UPDATES = 1;

-- 2A. Unit of Analysis Check (Encounter-Level vs. Patient-Level)
-- Finding: 101,766 unique encounters across 71,518 unique patients (~1.42 visits/patient).
-- Decision: Keep encounter-level granularity for hospital operations, while indexing 
-- patient_nbr to support longitudinal patient-level readmission analysis.
SELECT 
    COUNT(*)                     AS total_encounters,
    COUNT(DISTINCT encounter_id) AS unique_encounters,
    COUNT(DISTINCT patient_nbr)  AS unique_patients
FROM diabetic_data_raw;

-- 2B. Target Variable Distribution (Readmission Status)
-- Finding: NO = 54,864 (53.91%) | >30 days = 35,545 (34.93%) | <30 days = 11,357 (11.16%)
SELECT 
    readmitted, 
    COUNT(*) AS encounter_count,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM diabetic_data_raw
GROUP BY readmitted
ORDER BY encounter_count DESC;

-- 2C. Missingness Audit Across Partially Null Columns
-- Findings:
--   * weight:            98,569 NULLs (96.86% missing) -> DROP in clean table (unusable).
--   * medical_specialty: 49,949 NULLs (49.08% missing) -> Retain & impute as 'Unknown'.
--   * payer_code:        40,256 NULLs (39.56% missing) -> Retain & impute as 'Unknown'.
--   * race:               2,273 NULLs ( 2.23% missing) -> Retain & impute as 'Unknown'.
--   * diag_1 / 2 / 3:    21 / 358 / 1,423 NULLs        -> Retain & map missing diag_1 to 'Unknown'.
SELECT
    COUNT(*) AS total_rows,
    COUNT(*) - COUNT(weight)            AS weight_nulls,
    COUNT(*) - COUNT(medical_specialty) AS medical_specialty_nulls,
    COUNT(*) - COUNT(payer_code)        AS payer_code_nulls,
    COUNT(*) - COUNT(race)              AS race_nulls,
    COUNT(*) - COUNT(diag_1)            AS diag_1_nulls,
    COUNT(*) - COUNT(diag_2)            AS diag_2_nulls,
    COUNT(*) - COUNT(diag_3)            AS diag_3_nulls
FROM diabetic_data_raw;

-- 2D. Categorical Hygiene Check (Gender & Age Brackets)
-- Finding: 3 encounters have gender = 'Unknown/Invalid' -> Standardize to 'Unknown'.
-- Finding: All 10 age brackets ('[0-10)' to '[90-100)') are clean with zero nulls.
SELECT gender, COUNT(*) AS row_count FROM diabetic_data_raw GROUP BY gender ORDER BY row_count DESC;
SELECT age, COUNT(*) AS row_count FROM diabetic_data_raw GROUP BY age ORDER BY age;

-- 2E. Zero-Variance Medication Audit (Pharmacovigilance / Formulary Check)
-- Finding: 'examide' and 'citoglipton' are 'No' across all 101,766 rows (0 prescriptions).
-- Decision: Drop both zero-variance columns from the clean analytical table.
SELECT examide, citoglipton, COUNT(*) AS row_count
FROM diabetic_data_raw
GROUP BY examide, citoglipton;

-- 2F. Numeric Range & Outlier Verification (Safe Cast Check)
-- Finding: All 8 utilization metrics cast cleanly to positive integers with clinically plausible ranges:
--   time_in_hospital (1–14), num_lab_procedures (1–132), num_medications (1–81),
--   num_procedures (0–6), outpatient (0–42), emergency (0–76), inpatient (0–21), diagnoses (1–16).
SELECT
    MIN(CAST(time_in_hospital AS SIGNED))   AS min_los,
    MAX(CAST(time_in_hospital AS SIGNED))   AS max_los,
    MIN(CAST(num_lab_procedures AS SIGNED)) AS min_labs,
    MAX(CAST(num_lab_procedures AS SIGNED)) AS max_labs,
    MIN(CAST(num_medications AS SIGNED))    AS min_meds,
    MAX(CAST(num_medications AS SIGNED))    AS max_meds,
    MIN(CAST(number_diagnoses AS SIGNED))   AS min_dx,
    MAX(CAST(number_diagnoses AS SIGNED))   AS max_dx
FROM diabetic_data_raw;


-- ============================================================================
-- PHASE 3: DIMENSION MODELING (SPLITTING IDS_MAPPING INTO 3 LOOKUP TABLES)
-- ============================================================================
-- Data Quality Findings in ids_mapping_raw (67 rows):
--   1. Three separate lookup dictionaries are stacked vertically in a single CSV, 
--      separated by blank rows and inline header strings ('discharge_disposition_id' 
--      and 'admission_source_id').
--   2. IDs 6 (admission_type), 18 (discharge_disposition), and 17 (admission_source) 
--      have blank descriptions -> Standardized to 'Not Available'.
--   3. Several admission_source labels contain leading spaces and a spelling typo 
--      ('critial access hospital') -> Cleaned via TRIM() and REPLACE().

-- 3A. Dimension 1: Admission Type (8 rows)
DROP TABLE IF EXISTS dim_admission_type;
CREATE TABLE dim_admission_type (
    admission_type_id INT PRIMARY KEY,
    description       VARCHAR(255) NOT NULL
);

INSERT INTO dim_admission_type (admission_type_id, description)
WITH numbered_rows AS (
    SELECT admission_type_id, description, ROW_NUMBER() OVER () AS rn
    FROM ids_mapping_raw
),
section_bounds AS (
    SELECT
        MAX(CASE WHEN admission_type_id = 'discharge_disposition_id' THEN rn END) AS split_1,
        MAX(CASE WHEN admission_type_id = 'admission_source_id' THEN rn END)      AS split_2
    FROM numbered_rows
)
SELECT
    CAST(TRIM(admission_type_id) AS UNSIGNED),
    CASE 
        WHEN TRIM(description) = '' OR description IS NULL THEN 'Not Available'
        ELSE TRIM(description)
    END
FROM numbered_rows
CROSS JOIN section_bounds
WHERE rn < split_1
  AND TRIM(admission_type_id) <> ''
  AND admission_type_id IS NOT NULL;

-- 3B. Dimension 2: Discharge Disposition (30 rows)
DROP TABLE IF EXISTS dim_discharge_disposition;
CREATE TABLE dim_discharge_disposition (
    discharge_disposition_id INT PRIMARY KEY,
    description              VARCHAR(255) NOT NULL
);

INSERT INTO dim_discharge_disposition (discharge_disposition_id, description)
WITH numbered_rows AS (
    SELECT admission_type_id, description, ROW_NUMBER() OVER () AS rn
    FROM ids_mapping_raw
),
section_bounds AS (
    SELECT
        MAX(CASE WHEN admission_type_id = 'discharge_disposition_id' THEN rn END) AS split_1,
        MAX(CASE WHEN admission_type_id = 'admission_source_id' THEN rn END)      AS split_2
    FROM numbered_rows
)
SELECT
    CAST(TRIM(admission_type_id) AS UNSIGNED),
    CASE 
        WHEN TRIM(description) = '' OR description IS NULL THEN 'Not Available'
        ELSE TRIM(description)
    END
FROM numbered_rows
CROSS JOIN section_bounds
WHERE rn > split_1 
  AND rn < split_2
  AND TRIM(admission_type_id) <> ''
  AND admission_type_id IS NOT NULL;

-- 3C. Dimension 3: Admission Source (25 rows)
DROP TABLE IF EXISTS dim_admission_source;
CREATE TABLE dim_admission_source (
    admission_source_id INT PRIMARY KEY,
    description         VARCHAR(255) NOT NULL
);

INSERT INTO dim_admission_source (admission_source_id, description)
WITH numbered_rows AS (
    SELECT admission_type_id, description, ROW_NUMBER() OVER () AS rn
    FROM ids_mapping_raw
),
section_bounds AS (
    SELECT
        MAX(CASE WHEN admission_type_id = 'discharge_disposition_id' THEN rn END) AS split_1,
        MAX(CASE WHEN admission_type_id = 'admission_source_id' THEN rn END)      AS split_2
    FROM numbered_rows
)
SELECT
    CAST(TRIM(admission_type_id) AS UNSIGNED),
    CASE 
        WHEN TRIM(description) = '' OR description IS NULL THEN 'Not Available'
        ELSE REPLACE(TRIM(description), 'critial', 'critical')
    END
FROM numbered_rows
CROSS JOIN section_bounds
WHERE rn > split_2
  AND TRIM(admission_type_id) <> ''
  AND admission_type_id IS NOT NULL;


-- ============================================================================
-- PHASE 4: CLINICAL FEATURE ENGINEERING & CLEAN FACT TABLE BUILD
-- ============================================================================
-- Transformations Applied:
--   * Schema Hygiene: Dropped 'weight', 'examide', and 'citoglipton'; converted 
--     hyphenated medication column names to snake_case for SQL/BI compatibility.
--   * Data Typing: Downcast strings to right-sized integers (TINYINT, SMALLINT, INT).
--   * Feature 1 (age_midpoint): Numeric bracket midpoint for mean age calculations.
--   * Feature 2 (total_prior_visits): Composite prior outpatient + ED + inpatient score.
--   * Feature 3 (primary_diag_category): Mapped 700+ raw ICD-9 codes in diag_1 into 
--     10 standardized clinical organ-system groups (Diabetes, Circulatory, Respiratory, etc.).
--   * Feature 4 (num_active_diabetes_meds): Polytherapy count across 21 active agents.
--   * Feature 5 (readmitted_30d_flag & readmitted_any_flag): Binary KPI flags for CMS 
--     30-day readmission benchmarking.

DROP TABLE IF EXISTS diabetic_data_clean;
CREATE TABLE diabetic_data_clean (
    -- Primary & Foreign Keys
    encounter_id             INT PRIMARY KEY,
    patient_nbr              INT NOT NULL,
    admission_type_id        INT NOT NULL,
    discharge_disposition_id INT NOT NULL,
    admission_source_id      INT NOT NULL,

    -- Demographics & Administrative
    race                     VARCHAR(50) NOT NULL,
    gender                   VARCHAR(20) NOT NULL,
    age_group                VARCHAR(20) NOT NULL,
    age_midpoint             TINYINT NOT NULL,
    payer_code               VARCHAR(20) NOT NULL,
    medical_specialty        VARCHAR(100) NOT NULL,

    -- Utilization & Acuity Metrics
    time_in_hospital         TINYINT NOT NULL,
    num_lab_procedures       SMALLINT NOT NULL,
    num_procedures           TINYINT NOT NULL,
    num_medications          SMALLINT NOT NULL,
    number_outpatient        TINYINT NOT NULL,
    number_emergency         TINYINT NOT NULL,
    number_inpatient         TINYINT NOT NULL,
    total_prior_visits       SMALLINT NOT NULL,
    number_diagnoses         TINYINT NOT NULL,

    -- Clinical Diagnoses (Raw ICD-9 + Engineered Organ-System Grouping)
    diag_1                   VARCHAR(20),
    diag_2                   VARCHAR(20),
    diag_3                   VARCHAR(20),
    primary_diag_category    VARCHAR(50) NOT NULL,

    -- Glycemic Lab Results
    max_glu_serum            VARCHAR(20) NOT NULL,
    a1c_result               VARCHAR(20) NOT NULL,

    -- Active Diabetes Formulary (21 Agents; Hyphens Normalized to Underscores)
    metformin                VARCHAR(20) NOT NULL,
    repaglinide              VARCHAR(20) NOT NULL,
    nateglinide              VARCHAR(20) NOT NULL,
    chlorpropamide           VARCHAR(20) NOT NULL,
    glimepiride              VARCHAR(20) NOT NULL,
    acetohexamide            VARCHAR(20) NOT NULL,
    glipizide                VARCHAR(20) NOT NULL,
    glyburide                VARCHAR(20) NOT NULL,
    tolbutamide              VARCHAR(20) NOT NULL,
    pioglitazone             VARCHAR(20) NOT NULL,
    rosiglitazone            VARCHAR(20) NOT NULL,
    acarbose                 VARCHAR(20) NOT NULL,
    miglitol                 VARCHAR(20) NOT NULL,
    troglitazone             VARCHAR(20) NOT NULL,
    tolazamide               VARCHAR(20) NOT NULL,
    insulin                  VARCHAR(20) NOT NULL,
    glyburide_metformin      VARCHAR(20) NOT NULL,
    glipizide_metformin      VARCHAR(20) NOT NULL,
    glimepiride_pioglitazone VARCHAR(20) NOT NULL,
    metformin_rosiglitazone  VARCHAR(20) NOT NULL,
    metformin_pioglitazone   VARCHAR(20) NOT NULL,

    -- Regimen Summary & Readmission Outcomes
    num_active_diabetes_meds TINYINT NOT NULL,
    med_change               VARCHAR(10) NOT NULL,
    diabetes_med             VARCHAR(10) NOT NULL,
    readmitted_status        VARCHAR(10) NOT NULL,
    readmitted_30d_flag      TINYINT NOT NULL,
    readmitted_any_flag      TINYINT NOT NULL
);

INSERT INTO diabetic_data_clean
SELECT
    -- 1. Identifiers & Foreign Keys
    CAST(TRIM(encounter_id) AS UNSIGNED)             AS encounter_id,
    CAST(TRIM(patient_nbr) AS UNSIGNED)              AS patient_nbr,
    CAST(TRIM(admission_type_id) AS UNSIGNED)        AS admission_type_id,
    CAST(TRIM(discharge_disposition_id) AS UNSIGNED) AS discharge_disposition_id,
    CAST(TRIM(admission_source_id) AS UNSIGNED)      AS admission_source_id,

    -- 2. Standardized Demographics
    COALESCE(TRIM(race), 'Unknown') AS race,
    CASE 
        WHEN TRIM(gender) = 'Unknown/Invalid' OR gender IS NULL THEN 'Unknown'
        ELSE TRIM(gender)
    END AS gender,
    TRIM(age) AS age_group,
    CASE TRIM(age)
        WHEN '[0-10)'   THEN 5
        WHEN '[10-20)'  THEN 15
        WHEN '[20-30)'  THEN 25
        WHEN '[30-40)'  THEN 35
        WHEN '[40-50)'  THEN 45
        WHEN '[50-60)'  THEN 55
        WHEN '[60-70)'  THEN 65
        WHEN '[70-80)'  THEN 75
        WHEN '[80-90)'  THEN 85
        WHEN '[90-100)' THEN 95
        ELSE 0
    END AS age_midpoint,
    COALESCE(TRIM(payer_code), 'Unknown')        AS payer_code,
    COALESCE(TRIM(medical_specialty), 'Unknown') AS medical_specialty,

    -- 3. Utilization Metrics & Composite Prior Visits
    CAST(TRIM(time_in_hospital) AS UNSIGNED)   AS time_in_hospital,
    CAST(TRIM(num_lab_procedures) AS UNSIGNED) AS num_lab_procedures,
    CAST(TRIM(num_procedures) AS UNSIGNED)     AS num_procedures,
    CAST(TRIM(num_medications) AS UNSIGNED)    AS num_medications,
    CAST(TRIM(number_outpatient) AS UNSIGNED)  AS number_outpatient,
    CAST(TRIM(number_emergency) AS UNSIGNED)   AS number_emergency,
    CAST(TRIM(number_inpatient) AS UNSIGNED)   AS number_inpatient,
    (CAST(TRIM(number_outpatient) AS UNSIGNED) 
     + CAST(TRIM(number_emergency) AS UNSIGNED) 
     + CAST(TRIM(number_inpatient) AS UNSIGNED)) AS total_prior_visits,
    CAST(TRIM(number_diagnoses) AS UNSIGNED)   AS number_diagnoses,

    -- 4. ICD-9 Primary Diagnosis Grouping
    TRIM(diag_1) AS diag_1,
    TRIM(diag_2) AS diag_2,
    TRIM(diag_3) AS diag_3,

CASE
WHEN diag_1 IS NULL THEN 'Unknown'
WHEN TRIM(diag_1) LIKE '250%' THEN 'Diabetes'
WHEN TRIM(diag_1) LIKE 'V%' OR TRIM(diag_1) LIKE 'E%' THEN 'External / Supplementary'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 390 AND 459
OR TRIM(diag_1) = '785' THEN 'Circulatory'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 460 AND 519
OR TRIM(diag_1) = '786' THEN 'Respiratory'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 520 AND 579
OR TRIM(diag_1) = '787' THEN 'Digestive'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 800 AND 999 THEN 'Injury & Poisoning'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 710 AND 739 THEN 'Musculoskeletal'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 580 AND 629
OR TRIM(diag_1) = '788' THEN 'Genitourinary'
WHEN CAST(SUBSTRING_INDEX(TRIM(diag_1), '.', 1) AS UNSIGNED) BETWEEN 140 AND 239 THEN 'Neoplasms'
ELSE 'Other'
END AS primary_diag_category,

-- 5. Glycemic Labs
TRIM(max_glu_serum) AS max_glu_serum,
TRIM(A1Cresult)     AS a1c_result,

    -- 6. Standardized Medication Columns
    TRIM(metformin)                  AS metformin,
    TRIM(repaglinide)                AS repaglinide,
    TRIM(nateglinide)                AS nateglinide,
    TRIM(chlorpropamide)             AS chlorpropamide,
    TRIM(glimepiride)                AS glimepiride,
    TRIM(acetohexamide)              AS acetohexamide,
    TRIM(glipizide)                  AS glipizide,
    TRIM(glyburide)                  AS glyburide,
    TRIM(tolbutamide)                AS tolbutamide,
    TRIM(pioglitazone)               AS pioglitazone,
    TRIM(rosiglitazone)              AS rosiglitazone,
    TRIM(acarbose)                   AS acarbose,
    TRIM(miglitol)                   AS miglitol,
    TRIM(troglitazone)               AS troglitazone,
    TRIM(tolazamide)                 AS tolazamide,
    TRIM(insulin)                    AS insulin,
    TRIM(`glyburide-metformin`)      AS glyburide_metformin,
    TRIM(`glipizide-metformin`)      AS glipizide_metformin,
    TRIM(`glimepiride-pioglitazone`) AS glimepiride_pioglitazone,
    TRIM(`metformin-rosiglitazone`)  AS metformin_rosiglitazone,
    TRIM(`metformin-pioglitazone`)   AS metformin_pioglitazone,

    -- 7. Active Diabetes Regimen Count (Polytherapy Complexity)
    (
        (CASE WHEN TRIM(metformin)                  <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(repaglinide)                <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(nateglinide)                <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(chlorpropamide)             <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(glimepiride)                <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(acetohexamide)              <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(glipizide)                  <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(glyburide)                  <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(tolbutamide)                <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(pioglitazone)               <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(rosiglitazone)              <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(acarbose)                   <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(miglitol)                   <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(troglitazone)               <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(tolazamide)                 <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(insulin)                    <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(`glyburide-metformin`)      <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(`glipizide-metformin`)      <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(`glimepiride-pioglitazone`) <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(`metformin-rosiglitazone`)  <> 'No' THEN 1 ELSE 0 END) +
        (CASE WHEN TRIM(`metformin-pioglitazone`)   <> 'No' THEN 1 ELSE 0 END)
    ) AS num_active_diabetes_meds,

    -- 8. Regimen Adjustment & Readmission KPI Flags
    TRIM(`change`)                                                   AS med_change,
    TRIM(diabetesMed)                                                AS diabetes_med,
    TRIM(readmitted)                                                 AS readmitted_status,
    CASE WHEN TRIM(readmitted) = '<30' THEN 1 ELSE 0 END             AS readmitted_30d_flag,
    CASE WHEN TRIM(readmitted) IN ('<30', '>30') THEN 1 ELSE 0 END   AS readmitted_any_flag
FROM diabetic_data_raw;



-- ============================================================================
-- PHASE 5: STAR SCHEMA CONSTRAINTS (FOREIGN KEYS & INDEXES) & FINAL QA AUDIT
-- ============================================================================
-- Purpose: Enforce 100% referential integrity across Fact & Dimension tables
-- (enabling auto-detection in Power BI) and index high-cardinality filter columns.

ALTER TABLE diabetic_data_clean
ADD CONSTRAINT fk_admission_type
FOREIGN KEY (admission_type_id) REFERENCES dim_admission_type(admission_type_id),
ADD CONSTRAINT fk_discharge_disposition
FOREIGN KEY (discharge_disposition_id) REFERENCES dim_discharge_disposition(discharge_disposition_id),
ADD CONSTRAINT fk_admission_source
FOREIGN KEY (admission_source_id) REFERENCES dim_admission_source(admission_source_id),
ADD INDEX idx_patient_nbr (patient_nbr),
ADD INDEX idx_primary_diag (primary_diag_category),
ADD INDEX idx_readmitted_30d (readmitted_30d_flag);


-- Final Pipeline QA Reconciliation

-- Expected: 101,766 clean rows | 11,357 30-day readmissions (11.16% baseline rate)
--           Dimension row counts: 8 admission types | 30 discharge dispositions | 25 admission sources

SELECT
COUNT(*)                                  AS total_clean_encounters,
COUNT(DISTINCT patient_nbr)               AS unique_patients,
SUM(readmitted_30d_flag)                  AS readmitted_within_30d,
ROUND(AVG(readmitted_30d_flag) * 100, 2)  AS readmission_30d_rate_pct
FROM diabetic_data_clean;


SELECT 'dim_admission_type' AS dimension_table, COUNT() AS row_count FROM dim_admission_type
UNION ALL
SELECT 'dim_discharge_disposition', COUNT() FROM dim_discharge_disposition
UNION ALL
SELECT 'dim_admission_source', COUNT(*) FROM dim_admission_source;


