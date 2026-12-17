"""CIBGLOBALD-5228 - DMT_TCM_DEV copy of Diego's PREPRO load (same rows, duplicates, absent lines, products) with DEV
client codes and line ids <PREFIX>LIN..., plus rows made to fail: 10 lines keep a client code that is not in DEV
(rejected before the save) and 5 lines have End_Date__c before Start_Date__c (rejected by the save: VR Dates_In_Line,
chunk retried line by line). Optional size factor repeats the load with new ids (volume tests).

usage: python CIBGLOBALD-5228-make-test-files.py <dev_codes.txt> <out dir> <prefix> [factor]
"""
import csv, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
DIEGO = os.path.join(HERE, '..', 'diego')
codes_file, out, prefix = sys.argv[1:4]
factor = int(sys.argv[4]) if len(sys.argv) > 4 else 1
codes = [c.strip() for c in open(codes_file, encoding='utf-8-sig') if c.strip()]
read = lambda name: list(csv.DictReader(open(os.path.join(DIEGO, name), encoding='utf-8-sig')))
lines, rlt, lpi = read('CIBGLOBALD-5228-diego-lines.csv'), read('CIBGLOBALD-5228-diego-rlt.csv'), read('CIBGLOBALD-5228-diego-lpi.csv')


def new_id(old, copy):
    return old.replace('IFIT00LIN', f'{prefix}{copy}LIN' if factor > 1 else f'{prefix}LIN')


code_by_old, out_lines, out_rlt, out_lpi = {}, [], [], []
for copy in range(factor):
    for n, row in enumerate(lines):
        row = dict(row)
        old = row['Client_Code__c']
        if old not in code_by_old:
            code_by_old[old] = codes[len(code_by_old) % len(codes)]
        if not (copy == 0 and n % 70 == 5):  # 10 lines keep Diego's code: not found in DEV
            row['Client_Code__c'] = code_by_old[old]
        if copy == 0 and n % 140 == 9:       # 5 lines: End Date before Start Date (save rejected)
            row['End_Date__c'], row['Start_Date__c'] = '01/01/2024', '31/12/2025'
        row['Line_Id__c'] = new_id(row['Line_Id__c'], copy)
        row['Name'] = f"{prefix} {row['Name']}"[:80]
        out_lines.append(row)
    for row in rlt:
        row = dict(row)
        row['DMT_Line__r.Line_Id__c'] = new_id(row['DMT_Line__r.Line_Id__c'], copy)
        if row.get('DMT_RisklineTermId__c'):
            row['DMT_RisklineTermId__c'] = new_id(row['DMT_RisklineTermId__c'], copy)
        out_rlt.append(row)
    for row in lpi:
        row = dict(row)
        row['Line__r.Line_Id__c'] = new_id(row['Line__r.Line_Id__c'], copy)
        if row.get('EXTERNAL_ID'):
            row['EXTERNAL_ID'] = new_id(row['EXTERNAL_ID'], copy)
        out_lpi.append(row)

os.makedirs(out, exist_ok=True)
tag = f'{prefix}-x{factor}'
for name, rows in (('lines', out_lines), ('rlt', out_rlt), ('lpi', out_lpi)):
    path = os.path.join(out, f'CIBGLOBALD-5228-{tag}-{name}.csv')
    with open(path, 'w', encoding='utf-8-sig', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(path, len(rows))
