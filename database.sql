-- =====================================================================
-- Thesis database: Windows workstation performance in a bank
-- Focus: time lost due to HDD, CPU and RAM
-- Written in SQLite-style SQL (works with small changes in MySQL/PostgreSQL)
-- =====================================================================

PRAGMA foreign_keys = ON;

-- ---------------------------------------------------------------------
-- 1. ORGANISATION
-- ---------------------------------------------------------------------
CREATE TABLE branch (
    branch_id      INTEGER PRIMARY KEY AUTOINCREMENT,
    branch_code    TEXT NOT NULL UNIQUE,          -- anonymised, e.g. BR-01
    city           TEXT,
    branch_type    TEXT CHECK (branch_type IN ('head_office','main_branch','sub_branch','back_office'))
);

CREATE TABLE role (
    role_id        INTEGER PRIMARY KEY AUTOINCREMENT,
    role_name      TEXT NOT NULL UNIQUE,          -- teller, loan officer, customer service...
    hourly_cost    REAL NOT NULL                  -- salary + overhead per hour (for cost model)
);

-- Employees are ANONYMISED: no names, only a code
CREATE TABLE employee (
    employee_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    emp_code       TEXT NOT NULL UNIQUE,          -- e.g. E-0147
    branch_id      INTEGER NOT NULL REFERENCES branch(branch_id),
    role_id        INTEGER NOT NULL REFERENCES role(role_id),
    years_experience REAL
);

-- ---------------------------------------------------------------------
-- 2. HARDWARE AND SOFTWARE INVENTORY
-- ---------------------------------------------------------------------
CREATE TABLE workstation (
    workstation_id INTEGER PRIMARY KEY AUTOINCREMENT,
    asset_tag      TEXT NOT NULL UNIQUE,
    branch_id      INTEGER NOT NULL REFERENCES branch(branch_id),
    employee_id    INTEGER REFERENCES employee(employee_id),  -- main user
    os_version     TEXT NOT NULL,                 -- Windows 10 22H2, Windows 11...
    cpu_model      TEXT NOT NULL,
    cpu_cores      INTEGER,
    cpu_base_ghz   REAL,
    ram_gb         REAL NOT NULL,
    storage_type   TEXT NOT NULL CHECK (storage_type IN ('HDD','SSD','NVMe','Hybrid')),
    storage_gb     REAL,
    disk_free_pct  REAL,                          -- free space at inspection
    purchase_year  INTEGER,
    antivirus      TEXT
);

CREATE TABLE application (
    app_id         INTEGER PRIMARY KEY AUTOINCREMENT,
    app_name       TEXT NOT NULL UNIQUE,          -- core banking client, Outlook, browser...
    app_type       TEXT CHECK (app_type IN ('core_banking','office','browser','security','other'))
);

-- ---------------------------------------------------------------------
-- 3. MEASUREMENT SESSIONS (one monitoring run on one PC)
-- ---------------------------------------------------------------------
CREATE TABLE measurement_session (
    session_id     INTEGER PRIMARY KEY AUTOINCREMENT,
    workstation_id INTEGER NOT NULL REFERENCES workstation(workstation_id),
    start_time     TEXT NOT NULL,                 -- ISO 8601
    end_time       TEXT,
    tool_used      TEXT,                          -- perfmon, WPR, Resource Monitor
    sample_interval_sec INTEGER DEFAULT 5,
    notes          TEXT
);

-- Time-series counters from Performance Monitor
CREATE TABLE perf_sample (
    sample_id          INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id         INTEGER NOT NULL REFERENCES measurement_session(session_id) ON DELETE CASCADE,
    sample_time        TEXT NOT NULL,
    -- CPU
    cpu_pct            REAL,                      -- % Processor Time
    cpu_queue_length   REAL,                      -- Processor Queue Length
    -- RAM
    ram_available_mb   REAL,                      -- Available MBytes
    ram_committed_pct  REAL,                      -- % Committed Bytes In Use
    pages_per_sec      REAL,                      -- high = RAM shortage / paging
    -- Disk
    disk_busy_pct      REAL,                      -- % Disk Time
    disk_queue_length  REAL,                      -- Avg. Disk Queue Length
    disk_read_latency_ms  REAL,                   -- Avg. Disk sec/Read * 1000
    disk_write_latency_ms REAL,
    -- Context
    top_process        TEXT                       -- process using most resources
);
CREATE INDEX idx_perf_session_time ON perf_sample(session_id, sample_time);

-- ---------------------------------------------------------------------
-- 4. TIME LOSS EVENTS (the core of the thesis)
-- ---------------------------------------------------------------------
-- Boot, login and app launch timings
CREATE TABLE timing_measurement (
    timing_id      INTEGER PRIMARY KEY AUTOINCREMENT,
    workstation_id INTEGER NOT NULL REFERENCES workstation(workstation_id),
    session_id     INTEGER REFERENCES measurement_session(session_id),
    measure_type   TEXT NOT NULL CHECK (measure_type IN ('boot','login','app_launch','file_open','shutdown')),
    app_id         INTEGER REFERENCES application(app_id),   -- for app_launch
    measured_at    TEXT NOT NULL,
    duration_sec   REAL NOT NULL,
    method         TEXT CHECK (method IN ('stopwatch','screen_recording','event_log','WPA'))
);

-- Observed task execution (time-motion study)
CREATE TABLE task_type (
    task_type_id   INTEGER PRIMARY KEY AUTOINCREMENT,
    task_name      TEXT NOT NULL UNIQUE,          -- cash deposit, open account, print statement...
    role_id        INTEGER REFERENCES role(role_id),
    expected_sec   REAL                           -- ideal duration on a fast machine
);

CREATE TABLE task_observation (
    observation_id INTEGER PRIMARY KEY AUTOINCREMENT,
    employee_id    INTEGER NOT NULL REFERENCES employee(employee_id),
    workstation_id INTEGER NOT NULL REFERENCES workstation(workstation_id),
    task_type_id   INTEGER NOT NULL REFERENCES task_type(task_type_id),
    session_id     INTEGER REFERENCES measurement_session(session_id),
    observed_at    TEXT NOT NULL,
    total_sec      REAL NOT NULL,                 -- whole task duration
    waiting_sec    REAL NOT NULL DEFAULT 0,       -- time spent waiting on the PC
    freeze_count   INTEGER DEFAULT 0,             -- "Not responding" events
    suspected_bottleneck TEXT CHECK (suspected_bottleneck IN ('HDD','CPU','RAM','network','server','software','none','unknown')),
    other_factor   TEXT                           -- antivirus, Windows update, etc.
);
CREATE INDEX idx_obs_workstation ON task_observation(workstation_id);

-- Confounders: log them so you can exclude or control for them
CREATE TABLE confounder_event (
    event_id       INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id     INTEGER NOT NULL REFERENCES measurement_session(session_id),
    event_time     TEXT NOT NULL,
    event_type     TEXT NOT NULL CHECK (event_type IN ('antivirus_scan','windows_update','network_latency','server_slow','backup','other')),
    duration_sec   REAL,
    description    TEXT
);

-- ---------------------------------------------------------------------
-- 5. SURVEY (perceived delays)
-- ---------------------------------------------------------------------
CREATE TABLE survey_response (
    response_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    employee_id    INTEGER NOT NULL REFERENCES employee(employee_id),
    answered_on    TEXT NOT NULL,
    satisfaction_1to5      INTEGER CHECK (satisfaction_1to5 BETWEEN 1 AND 5),
    est_wait_min_per_day   REAL,                  -- self-reported lost minutes
    freezes_per_day        INTEGER,
    slowest_moment         TEXT,                  -- 'startup','opening app','printing'...
    perceived_cause        TEXT CHECK (perceived_cause IN ('HDD','CPU','RAM','network','software','unknown')),
    comment                TEXT
);

-- ---------------------------------------------------------------------
-- 6. COST-BENEFIT OF UPGRADES
-- ---------------------------------------------------------------------
CREATE TABLE upgrade_option (
    upgrade_id     INTEGER PRIMARY KEY AUTOINCREMENT,
    description    TEXT NOT NULL,                 -- 'HDD to 256GB SSD', '4GB to 8GB RAM'
    component      TEXT CHECK (component IN ('HDD','CPU','RAM','full_replacement')),
    unit_cost      REAL NOT NULL,
    install_minutes REAL,
    expected_life_years REAL DEFAULT 3
);

-- Before/after tests for workstations that were upgraded (or lab-tested)
CREATE TABLE upgrade_test (
    test_id        INTEGER PRIMARY KEY AUTOINCREMENT,
    workstation_id INTEGER NOT NULL REFERENCES workstation(workstation_id),
    upgrade_id     INTEGER NOT NULL REFERENCES upgrade_option(upgrade_id),
    boot_before_sec  REAL,
    boot_after_sec   REAL,
    login_before_sec REAL,
    login_after_sec  REAL,
    app_launch_before_sec REAL,
    app_launch_after_sec  REAL,
    tested_on      TEXT
);

-- ---------------------------------------------------------------------
-- 7. ANALYSIS VIEWS
-- ---------------------------------------------------------------------

-- Average timings by storage type, RAM size
CREATE VIEW v_timing_by_config AS
SELECT w.storage_type,
       w.ram_gb,
       t.measure_type,
       COUNT(*)            AS n,
       ROUND(AVG(t.duration_sec),1) AS avg_sec,
       ROUND(MAX(t.duration_sec),1) AS max_sec
FROM timing_measurement t
JOIN workstation w USING (workstation_id)
GROUP BY w.storage_type, w.ram_gb, t.measure_type;

-- Which resource is the bottleneck? (share of samples above thresholds)
CREATE VIEW v_bottleneck_share AS
SELECT s.workstation_id,
       COUNT(*) AS samples,
       ROUND(100.0 * SUM(p.cpu_pct > 85) / COUNT(*), 1)                 AS pct_cpu_high,
       ROUND(100.0 * SUM(p.pages_per_sec > 20 OR p.ram_available_mb < 500) / COUNT(*), 1) AS pct_ram_pressure,
       ROUND(100.0 * SUM(p.disk_busy_pct > 90 OR p.disk_read_latency_ms > 25) / COUNT(*), 1) AS pct_disk_high
FROM perf_sample p
JOIN measurement_session s USING (session_id)
GROUP BY s.workstation_id;

-- Waiting time per employee per task, and its cost
CREATE VIEW v_waiting_cost AS
SELECT o.employee_id,
       w.storage_type,
       w.ram_gb,
       COUNT(*)                              AS tasks,
       ROUND(SUM(o.waiting_sec)/60.0, 1)     AS waiting_min,
       ROUND(100.0 * SUM(o.waiting_sec) / SUM(o.total_sec), 1) AS waiting_pct,
       ROUND(SUM(o.waiting_sec)/3600.0 * r.hourly_cost, 2)     AS waiting_cost
FROM task_observation o
JOIN employee e   USING (employee_id)
JOIN role r       ON r.role_id = e.role_id
JOIN workstation w ON w.workstation_id = o.workstation_id
GROUP BY o.employee_id, w.storage_type, w.ram_gb;

-- Upgrade payback: yearly time saved (boot + login) vs cost
-- Assumes 1 boot and 1 login per working day, 250 working days
CREATE VIEW v_upgrade_payback AS
SELECT u.description,
       COUNT(*)                                            AS machines_tested,
       ROUND(AVG(t.boot_before_sec - t.boot_after_sec),1)  AS boot_saved_sec,
       ROUND(AVG(t.login_before_sec - t.login_after_sec),1) AS login_saved_sec,
       ROUND(AVG(t.boot_before_sec - t.boot_after_sec
               + t.login_before_sec - t.login_after_sec) * 250 / 3600.0, 1) AS hours_saved_per_year,
       u.unit_cost
FROM upgrade_test t
JOIN upgrade_option u USING (upgrade_id)
GROUP BY u.upgrade_id;
