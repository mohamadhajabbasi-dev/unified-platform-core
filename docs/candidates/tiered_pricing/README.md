# Explicit wholesale tier replacement


## VERIFY-DEPENDENT-PRICING / BUILD-EXPLICIT-TIER-PRICING — 2026-12-06
- Corrected dependent candidate 4a93bba9d1850fa98cb71a91423ff09ec1124d2a run 47667043234 SUCCESS 2/2; targeted 146137301328 explicit original basis, fixed/percent, rounded new basis, chain/cycle and wrong tenant/variant rejection, atomicity/history/replay and direct bulk regressions/four actual races PASS. Retain tested head.
- Independent tier candidate on that tested head generalizes the same invoker price writer, previous overloads forward to it. Explicit map of all existing wholesale tier IDs to new amounts in same currency/quantum; preserve quantity ranges, minimum and old price/tier IDs, new successor tiers in existing catalog.price_quantity_tiers, no new relation or automatic pricing policy. Missing/unknown/invalid tier values fail atomically, historical and current quantity lookup, exact replay and conflicting replay covered. Targeted CI required, no claim of execution yet. No numbered migration, permanent formula, or production/legacy access. PR #90 observed 85/86 success, one running, zero failures; 23/27/7 unchanged.
