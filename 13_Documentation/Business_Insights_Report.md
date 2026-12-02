# Business analysis: 46 questions

The SQL is in [`08_SQL_Analytics/04_Business_Analysis_Queries.sql`](../08_SQL_Analytics/04_Business_Analysis_Queries.sql) and the full output is in [`11_Testing_and_Validation/results/business_queries_sandbox_output.txt`](../11_Testing_and_Validation/results/business_queries_sandbox_output.txt). The same queries were run on the laptop build and gave the same values (the only differences were number formatting and the order of one tied row, which the current version of the script breaks with an extra sort key).

**Read this first.** The data is fictional. The generator was written to behave like a homebuilder (a seasonal sales curve, rising costs in 2021–2022, more incentives when rates rose, schedule slippage that compounds), so some of these "findings" are patterns that were put in on purpose and then measured. The value of this section is in how each question is turned into SQL and how the result would be used, not in the numbers as facts about any real company.

Definitions used throughout: an **order** is a signed contract (contract date); **revenue and margin** are recognized at **closing**; **backlog** is signed but not closed or cancelled; **gross margin** = (net sales price − total job cost) / net sales price. "2026" means January to November, because the data runs through 2026-11-30.

---

## Sales

### Q01. Orders, cancellations, closings, revenue and margin by year

| Year | Gross orders | Cancels | Net orders | Cancel % | Closings | Revenue $M | Avg price | GM % |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 2020 | 791 | 76 | 715 | 9.6 | 274 | 104.5 | 381,270 | 19.4 |
| 2021 | 1,226 | 85 | 1,141 | 6.9 | 1,012 | 418.5 | 413,534 | 19.4 |
| 2022 | 920 | 149 | 771 | 16.2 | 1,105 | 554.7 | 502,028 | 25.2 |
| 2023 | 800 | 120 | 680 | 15.0 | 697 | 362.3 | 519,862 | 25.1 |
| 2024 | 886 | 77 | 809 | 8.7 | 751 | 391.5 | 521,317 | 25.3 |
| 2025 | 945 | 76 | 869 | 8.0 | 868 | 467.4 | 538,470 | 26.9 |
| 2026 | 880 | 62 | 818 | 7.0 | 829 | 440.0 | 530,775 | 27.8 |

Built from `rpt.vw_MonthlyDivisionKPIs`, so cancellations here are counted in the month they happen (Q15 uses contract cohorts instead). 2021 was the order peak; 2022 was the revenue peak because the 2021 orders closed the following year. Margin stepped up from 19% to 25% in 2022, when prices rose faster than costs (Q22), and has crept up since. With 2026 at 818 net orders through November, the year should land close to 2025. For planning, the useful point is the lag: closings follow orders by roughly six months, so the 2026 order run rate is a reasonable guide to first-half 2027 revenue.

### Q02. Which divisions grew revenue from 2024 to 2025, and did margin follow?

Phoenix (+162%), Salt Lake City (+151%) and Columbus (+118%) grew fastest, all because new communities opened. Phoenix's margin fell from 27.9% to 25.9% while it grew, so the growth was partly bought. Jacksonville (−43%), San Antonio (−18%) and Denver (−18%) shrank; Denver's margin still went up (25.0% → 29.1%). Growth and margin don't move together here, so division reviews should look at both, not revenue alone.

### Q03. Is there a selling season?

Average net orders by calendar month (2021–2025), indexed so the average month = 100:

| Jan | Feb | Mar | Apr | May | Jun | Jul | Aug | Sep | Oct | Nov | Dec |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 93 | 106 | 120 | 127 | 115 | 110 | 102 | 94 | 88 | 89 | 82 | 75 |

Spring is the selling season: April runs 27% above an average month and December 25% below. Spec homes that will be finished in March–May have the best chance of selling quickly, so spec start timing should aim for completions just before spring. Incentive budgets are better spent in the slow months than in April.

### Q04. Top communities by 2026 revenue

Stone Village (Austin) leads with $13.98M from 20 closings at a 36.6% margin; it has the highest average price of the top ten ($698,928). Nine of the top ten are single-family communities. Thistle Hollow (Houston) has the most closings (27) but a 25.1% margin. The top-ten list mixes high-price/high-margin and high-volume/average-margin communities, which is worth keeping in mind when land for the next phase is priced.

### Q05. Sales pace per open community (2026)

Net orders divided by community-months open. Orlando sells 2.09 homes per community per month; Indianapolis (0.98), Boise (0.96) and San Antonio (0.94) are under one. Below about one sale per month a community takes years to sell out and carries its land and model costs the whole time. The slow divisions are the first place to test pricing or incentives, or to slow down spec starts (see Q38).

### Q06. Backlog at 2026-11-30

267 homes worth $150.4M. Salt Lake City has the largest backlog by value ($12.7M, 18 homes), and its contracts have been waiting longest along with Indianapolis (145 and 147 days on average). 17 contracts are already past their scheduled closing date and another 133 are scheduled to close in the next 90 days. Those 150 homes are most of the revenue the company can count on through February 2027. The 17 overdue contracts should be reviewed one by one with the closing coordinators.

### Q07. Sales rep leaderboard vs. pro-rated quota (2026)

Ranked within the division the rep belonged to when the contract was signed (SCD Type 2). Carlos Hamilton (Raleigh, 127% of pro-rated quota) and Mohammed Munoz (Orlando, 109%) are ahead; Christina Bell (Charlotte, 60%) and Melissa Guzman (Columbus, 52%) are well behind. Madison Kennedy is listed under Houston with 27 closings even though she now works in Dallas-Fort Worth; the history-preserving join is what keeps her results with the team that earned them. Quotas look uneven (from 18 to 40 units a year), which may say more about how they were set than about the reps.

### Q08. Realtor vs. direct sales

Direct sales are 52.4% of contracts, realtor co-broke 47.6%. Average net price is nearly identical ($499,355 vs. $498,599), incentives are slightly higher with a realtor (4.20% vs. 4.03%), and so are cancellations (10.2% vs. 9.8%). There's no sign that realtor deals are lower quality; the cost difference is the commission, which this dataset doesn't hold.

## Pricing and incentives

### Q09. Net price per square foot by series and contract year

All five series rose from about $150–168/sq ft in 2020 to $211–243 in 2026. Estate has the highest price per foot ($243 in 2026) and Classic the lowest ($211). Classic was mid-pack in 2022 and has risen the least since, which lines up with it being the lowest-margin series (Q21).

### Q10. Incentives as % of gross price

| Contract year | Presale % | Spec % | All % | Incentives $M |
|---|---:|---:|---:|---:|
| 2021 | 0.38 | 0.66 | 0.47 | 2.6 |
| 2022 | 1.49 | 3.28 | 2.38 | 12.0 |
| 2023 | 5.53 | 8.62 | 7.41 | 33.2 |
| 2024 | 4.73 | 7.41 | 6.29 | 31.7 |
| 2025 | 3.91 | 6.39 | 5.31 | 28.2 |
| 2026 | 3.62 | 6.03 | 4.95 | 24.4 |

Incentives went from almost nothing in 2021 to 7.4% of price in 2023 and have eased each year since. Specs always need about 2.5 points more than presales. Tracking the spec vs. presale gap by community would show where specs are being built that buyers don't want.

### Q11. Base-price changes by year

2021 had 1,779 increases and no reductions. 2023 flipped: 529 reductions against 282 increases. Since 2024 increases are back (637 so far in 2026) but small, about 1.2% each. Combined with Q10, the pattern is that list prices are sticky and incentives do most of the adjusting, which protects appraisals and the prices of homes already under contract.

### Q12. Do spec homes that sit longer cost more to sell?

| When the spec sold | Specs | Incentive % | GM % |
|---|---:|---:|---:|
| Before completion | 1,313 | 4.30 | 25.0 |
| 0–30 days after | 340 | 5.06 | 25.7 |
| 31–90 days after | 544 | 6.35 | 24.6 |
| 91–180 days after | 514 | 8.04 | 23.4 |
| 180+ days after | 44 | 9.47 | 25.9 |

Incentives rise at every step. A spec sold 91–180 days after completion gives up almost twice the incentive of one sold before completion. (The 180+ bucket has only 44 homes; its margin is not reliable.) This is the strongest argument in the dataset for pricing specs to sell before they are finished.

### Q13. Lot premiums by community type

About 43–45% of contracts carry a lot premium in every community type. The premium is about $19–20k except in Luxury Estates ($33k). As a share of base price, premiums are highest in townhome communities (2.63%) and lowest in Luxury Estates (1.59%). There may be room to charge more for premium lots in the luxury communities.

### Q14. Design options

Buyers spend 5.9–7.3% of base price on options, highest in the Villa and Classic series. The top revenue option is the extended covered patio ($6.9M, 417 homes). Cabinet, countertop and flooring upgrades make up most of the rest of the top ten, at 42–46% margin. See Q26 for how option margins compare with home margins.

## Cancellations

### Q15. Cancellation rate by contract cohort and reason

The 2022 cohort cancelled most (16.6%), and in that cohort market reasons (41) were as common as financial ones (41), with personal reasons at 52. Every other year financial reasons lead. Builder-related cancellations peaked at 19 in 2022, which matches the longest build times (Q27). The 2026 cohort (6.4%) is still young, so its final rate will be higher.

### Q16. Who cancels?

| Financing | Contracts | Cancel % |
|---|---:|---:|
| USDA | 87 | 17.2 |
| FHA | 1,139 | 14.7 |
| VA | 622 | 11.7 |
| Jumbo | 334 | 11.1 |
| Conventional | 3,423 | 9.5 |
| Cash | 843 | 3.4 |

By buyer type, first-time buyers cancel most (12.7%) and empty nesters least (5.8%). Financing type is the clearer signal. Requiring a full pre-approval (not a pre-qualification) for FHA and USDA buyers, and checking in with their lender at fixed points before closing, is where to focus.

### Q17. How soon after signing do cancellations happen?

16.3% within 14 days, 36.3% in days 15–45, 22.6% in days 46–90 and 24.8% after that. More than half (52.6%) happen in the first 45 days, which is roughly the mortgage approval window. Construction on a presale shouldn't start until a contract is past this window, or at least until the loan is approved.

### Q18. Reps with the highest cancellation rates (30+ contracts)

The company rate on this basis is 10.0%. Jack Jackson (Charlotte) is at 25.0% (10 of 40) and Mei Roberts (Denver) at 20.4%. With 40–90 contracts per rep these differences are only a few contracts each, so this is a list for a conversation with the sales manager, not evidence of a problem.

### Q19. Deposits on cancelled contracts

Refunds only happen for four reasons. Financing Denied is refunded at 54.6% (the financing contingency), Appraisal Gap at 43.0%, Construction Delays at 39.6% and Job Relocation at 20.2%. Every other reason keeps the full deposit; across all reasons $8.2M of the $9.7M paid was kept. Construction Delays is the reason the company controls, and its refunds cost about $271k.

## Margin and cost

### Q20. What explains the margin gap between divisions? (2026)

Atlanta (34.0%) and Nashville (33.5%) lead; Kansas City (18.6%) and Oklahoma City (17.6%) trail. The low-margin divisions don't have unusually high costs per square foot ($143 and $130), they have low prices ($176 and $158 per sq ft) and the highest incentives (5.9% and 6.2%). The problem in those two markets is price, not construction cost.

### Q21. Most and least profitable plans (2024–2026, 20+ closings)

Townhome plans take the top four places (32.9–35.2% margin), with The Sterling (Signature, 3,950 sq ft) fifth at 32.7%. The bottom five are smaller Classic and Villa plans (15.8–19.8%). The Aspen and The Bradford sell well (137 and 179 closings) at 15.8% and 16.7%, so they carry a lot of volume at a thin margin. A plan review (re-pricing, or value-engineering the spec level) should start with those two.

### Q22. Job cost vs. price per square foot

| Close year | Cost/sq ft | YoY | Price/sq ft | YoY |
|---|---:|---:|---:|---:|
| 2021 | 139.96 | +11.4% | 173.67 | +11.4% |
| 2022 | 151.52 | +8.3% | 202.65 | +16.7% |
| 2023 | 153.25 | +1.1% | 204.65 | +1.0% |
| 2025 | 156.76 | +3.1% | 214.47 | +5.3% |
| 2026 | 159.71 | +1.9% | 221.20 | +3.1% |

2022 is where margin was made: prices rose twice as fast as costs. Since then both have grown slowly with price slightly ahead.

### Q23. Budget vs. actual by cost category

Overall, final costs come in 0.8% over budget (1.1% if land, which never varies, is left out). Mechanical, electrical & plumbing (1.63%) and options & upgrades (1.65%) overrun most, and MEP is over budget on 67.8% of homes. Budgets for MEP are the first to revisit.

### Q24. Variance purchase orders

Scope changes are most of the count (7,900 VPOs, $15.7M) but rework has the largest average ($4,260). Variance spend peaked at 2.36% of original PO value in 2021 and has settled around 1.4–1.5%. Rework is the one that points to a quality problem and is worth tracking by vendor.

### Q25. Margin by sale type (2024–2026 closings)

Model homes earn the most (34.0%) despite the highest incentives (7.5%) because they carry upgrades and lot premiums. Presales earn 27.1% and specs 26.0%. One point of margin on 1,387 specs over three years is about $7M.

### Q26. Option margins vs. home margin

Every option category earns more than the 24.8% home margin. Lighting & electrical earns 52.2%, cabinetry 45.3% and structural 40.7%; appliances are lowest at 30.4%. Selling options is the cheapest margin available, so design-studio appointments early in the contract matter.

## Construction

### Q27. Build time by start year

Average days from start to completion went from 188 (2022 starts) to 164.5 (2026 starts so far), and the 90th percentile from 226 to 192. The 2026 cohort is incomplete and biased towards faster builds (slow ones haven't finished), so the true 2026 average will be somewhat higher.

### Q28. Where do schedules slip?

| Milestone | Avg cumulative delay (days) | % late |
|---|---:|---:|
| Permit issued | 1.4 | 13.7 |
| Foundation | 3.4 | 33.5 |
| Framing | 5.3 | 49.0 |
| Dried-in | 7.5 | 60.8 |
| MEP rough-in | 9.6 | 69.6 |
| Drywall | 11.6 | 75.6 |
| Final inspection | 13.7 | 81.0 |
| CO issued | 15.8 | 84.4 |

Delays accumulate steadily; no single stage is the bottleneck. Vendor performance is the most common new-delay cause (25.8%), then material shortages (17.7%) and weather (17.4%). Because the delay is cumulative, catching a home that is late at framing is worth more than chasing it at final inspection.

### Q29. Divisions with the most late completions (2025–2026)

Dallas-Fort Worth has the highest share of homes finishing more than 14 days late (35.8%), then Orlando (31.2%) and Boise (30.5%). Phoenix is lowest (18.5%) despite building the most homes (130). Phoenix's scheduling practices are worth looking at for the other divisions.

### Q30. Do slower builds earn less?

Grouping closed homes into build-time quartiles, margin is 24.0% for the fastest quartile and 25.0–25.2% for the other three. In this data slow builds don't cost margin. Job cost here has no interest or overhead category, so extra days don't add cost; real data would likely give a different answer.

### Q31. Contract-to-close days by sale type

Presales take 216–246 days from contract to close because the home is built after signing. Specs take 40–69 days and model homes a constant 28 days. The presale cycle got 30 days shorter from 2022 to 2026, matching the faster builds.

## Vendors and purchasing

### Q32. Top vendors by spend

The largest vendor, Prairie Home Technologies (options), had $20.6M of POs. Two of the top ten are flagged for variance spend more than twice their trade's average: Evergreen Design Installations Group (5.14% vs. 1.73%) and Frontier HVAC & Plumbing (3.83% vs. 1.78%). Those are the two to review at the next vendor meeting.

### Q33. On-time completion by trade

On-time rates fall with each trade in sequence: site work 66.5%, framing 51.0%, exterior 39.2%, MEP 30.4%, interior finishes 19.0%, options 15.6%. This mostly reflects the same compounding delay as Q28: PO schedule dates are set at the original plan and never moved, so later trades inherit earlier delays. The on-time KPI is only fair to later trades if their PO dates are re-baselined when the schedule changes. As it stands it measures the schedule more than the vendor.

### Q34. Vendor concentration

Several division–trade pairs use only two vendors, with one holding 70–92% of the spend (for example Orlando site work at 92.1% and Boise site work at 88.1%). If that vendor has a problem, the division's whole pipeline stops at that trade. A second qualified vendor in these pairs is cheap insurance.

### Q35. Open POs with vendors whose insurance has expired

21 vendors with expired insurance still have 72 open POs worth $3.64M, and another 47 vendors with 187 open POs ($9.53M) expire by the end of February 2027. The largest exposures with expired insurance are BlueLine Paint & Finish (14 open POs, $967k) and Superior HVAC & Plumbing (9, $516k). This is a compliance problem that should block new POs until certificates are renewed. It is a good example of a check that belongs in the purchasing system rather than a report.

## Inventory

### Q36. Unsold inventory at each quarter-end

Specs under construction fell from about 200 through 2025 to 125 at 2026-11-30, and completed unsold specs held between 41 and 69. Homes under contract peaked at 344 in mid-2026. The spec pipeline is being run down, which matches the lower 2026 spec starts in Q39.

### Q37. Completed specs unsold for 90+ days

14 homes across 13 divisions, about $6.4M at list price. The oldest is in Houston (203 days since completion). These homes get the largest incentives (Q12), so a named list with a price plan for each is worth more than a summary.

### Q38. Months of supply at 2026-11-30

Unsold started homes divided by average monthly net orders for September–November 2026:

| Highest | MoS | Lowest | MoS |
|---|---:|---|---:|
| Boise | 6.6 | Phoenix | 0.6 |
| Dallas-Fort Worth | 5.3 | Indianapolis | 1.1 |
| Houston | 4.8 | San Antonio | 1.2 |

Four to six months is a common comfort range. Boise and Dallas-Fort Worth have more specs than their sales pace supports and should pause spec starts; Phoenix, Indianapolis and San Antonio are short of homes to sell and could start more. The company figure in Power BI is 2.9 months.

### Q39. Spec share of starts

Specs were 26% of starts in 2021, when presales were easy, and 55–56% in 2023–2024, when buyers wanted homes they could close on quickly. In 2026 the share is back down to 43%.

## Customers

### Q40. Buyer mix by contract year

| Year | First-time | Move-up | Empty nester | Relocation | Investor |
|---|---:|---:|---:|---:|---:|
| 2020 | 35.1 | 36.4 | 10.1 | 11.9 | 6.4 |
| 2023 | 33.5 | 31.0 | 15.0 | 12.4 | 8.1 |
| 2026 | 27.7 | 26.4 | 26.8 | 11.9 | 7.2 |

Empty nesters went from 10% of buyers to 27%; first-time and move-up buyers both lost share. Empty nesters cancel least (Q16) and often pay cash, so the shift helps backlog quality. It also suggests more single-story plans and active-adult communities.

### Q41. Lead sources

The website brings in the most contracts (29.5%), then realtors (23.4%) and Zillow (13.0%). Referrals cancel least (8.2%); events cancel most (12.4%) but are only 2.9% of contracts. Average prices are within about $20k of each other across sources. Without marketing cost per source, this can't say which channel is most efficient, which would be the next data to bring in.

### Q42. Buyer age band

Buyers aged 35–49 are the largest group (2,101 contracts) and buy the biggest homes (2,592 sq ft, $521,932). Buyers 65+ buy the smallest and cheapest homes but spend the most on options as a share of base price (6.98%).

### Q43. Repeat buyers

56 customers have more than one closed purchase. All of them are investors, with 254 closings and $123.9M of revenue between them. That is about 4.5 homes each, enough that a named account manager for the largest investors would be worth considering.

## Payments

### Q44. Money still to come in

$144.2M of closing funds is scheduled on 267 contracts (the backlog), 146 of them due by the end of February 2027. Eight option deposits ($160k) are overdue. The overdue deposits are small, but each is a buyer who might be about to cancel.

### Q45. Payment timeliness

Closing funds and change-order payments are always on time. Earnest money is paid on or before the due date only 32.8% of the time and option deposits 41.1%, both about one day late on average (7 days at most). The deposit due date may simply be too tight; a 3-day grace period would match how buyers actually pay.

### Q46. Returned earnest-money payments

60 of 2,939 earnest-money checks were returned (2.04%). No ACH, wire or cashier's check payment was. Asking for ACH or wire for earnest money would remove the problem.
