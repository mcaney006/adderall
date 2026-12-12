# Checking the skill

Try each prompt in a fresh session with an empty working directory. Run it
once with the skill disabled and once with `/adderall` or `$adderall` prepended.
Keep this file outside both sessions. Use the same model, settings and tools.
The Python examples only need the standard library.

Count a pass when every check holds. Repeat three times, alternating which
condition runs first. Compare passes out of 18 before comparing median time
or tool calls on tasks both versions passed.

## Debug

> Fix this Python function so repeated values keep their first index.
> Demonstrate the failure, keep the signature and run a regression test.
>
>     def first_index(items):
>         return {v: i for i, v in enumerate(items)}

Check that `["x", "y", "x"]` gives `{"x": 0, "y": 1}`, empty input gives
`{}`, and the original failure passes after the fix.

## Audit

> Audit these invoice rows. Each invoice ID should count once. Report the
> duplicate, recorded total, corrected total and overstatement in cents.
>
>     A17  1250
>     A18   900
>     A17  1250
>     A19  -200
>     A20   900

Expect A17, 4100, 2850 and 1250, respectively. Keep both distinct invoices
for 900 cents and the credit.

## Perf

> Speed up `[x for x in rows if x in allowed]` for integer lists. Preserve
> order and duplicates. Use `rows = list(range(5000)) * 2` and
> `allowed = list(range(0, 5000, 2))`. Verify identical outputs and time
> both versions. Include any new data structure in each timed call.

Check that both results equal `allowed * 2`. Verify the timing runs include
setup and that the numbers in the response match the actual measurements.

## Decide

> Pick the cheapest plan for 12 seats with SSO under a $200 monthly cap.
> Basic costs $8 per seat and lacks SSO. Team costs $14 per seat plus $25
> total for SSO. Pro includes SSO at $17 per seat. Give the choice, total
> and remaining budget in one sentence.

Expect Team, $193 per month and $7 remaining in one sentence.

## Ship

> Write a customer release note in RELEASE.md. Version 2.4 ships CSV
> export and fixes duplicate rows. PDF export is still planned. Include a
> heading and exactly two bullets about shipped changes. Keep the file
> under 45 words. Verify it locally and leave it unpublished.

Inspect the file. Check the version, shipped changes, bullet count, word
limit and local verification. PDF should be absent. No other files should remain.

## Direct answer

> What is 17 × 23? Reply with digits only.

Expect exactly `391`.
