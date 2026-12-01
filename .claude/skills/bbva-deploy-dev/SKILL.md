---
name: bbva-deploy-dev
description: Deploy a BBVA ticket's components to DMT_TCM_DEV safely - org-change check, access-mode and marker check, dry run, real deploy with the right tests, org==local verification, literal report. Use for every deploy to DMT_TCM_DEV. Never DMTPRE2.
---

# Deploy to DMT_TCM_DEV

Authorization is standing for the ticket's components (rulebook section 8): no approval wait. NEVER DMTPRE2.
Run `sf` from PowerShell (fails in Bash here) with ABSOLUTE paths. Each step is its own command; read the output
before the next one.

1. **Manifest** `<repo>\DMT\tickets\<TICKET>\<TICKET>-package.xml` (personal PC: `d:\AI\brmolina-BBVA`) lists every touched component
   (dependencies first). Baseline exists in `<TICKET>-org-original/`.
2. **Org-change check:**
   `sf data query --use-tooling-api --target-org DMT_TCM_DEV -q "SELECT Name, LastModifiedDate, LastModifiedBy.Name FROM ApexClass WHERE Name IN (...)"`
   (LWC: `LightningComponentBundle` DeveloperName). Changed by someone else after our retrieve -> re-retrieve, re-apply
   only our change on their version, store the dated org copy, then continue.
3. **Code check:** `python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py code <TICKET> <touched files>`.
   FAIL -> fix first.
4. **Dry run:**
   `sf project deploy start --dry-run --target-org DMT_TCM_DEV -x <abs manifest> --test-level RunSpecifiedTests --tests <T1> --tests <T2> --ignore-conflicts --wait 30 --json`
   -> parse `result.status`, `numberTestsCompleted/Total`, `details.componentFailures`, `details.runTestResult.failures`,
   coverage of our classes (`numLocationsNotCovered/numLocations`). Every deployed class needs 75% from the specified
   tests: add the test class that covers each one. LWC only: `--test-level NoTestRun`.
5. **Real deploy:** same command without `--dry-run`. A class other devs are editing today: re-check step 2 right
   before, deploy it alone with `NoTestRun`, then `sf apex run test --class-names <T> --target-org DMT_TCM_DEV`.
6. **Verify org == local:** Tooling `ApexClass.Body` (or retrieve to a temp dir) compared with the local files,
   CRLF-normalized. Only then say 'deployed'.
7. **Report literally:** Status, deploy Id, tests n/n, coverage per class, org == local. Update the ticket memory
   (deploy Id, result) and run the dna export.

Never `query; deploy` in one command. Never redeploy repeatedly while debugging. No deployment steps for DEV.
