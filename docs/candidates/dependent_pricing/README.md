# Explicit original-dependent pricing candidate


## VERIFY-BULK-POPULATED / BUILD-DEPENDENT-PRICING-CANDIDATE — 2026-12-06
- Exact bulk candidate 8ddc3339b387d977bf76cf92f4684788a66db0c6 run 47666267348 SUCCESS 2/2; populated job 146134845065 verified exact prior domain rows/relation inventory, existing order/reservation, rejected stale checkout with zero effects, fresh checkout and old replay. Targeted job 146134845194 acceptance and four real lock races PASS. Tested bulk branch retained unchanged for forward-port after verified 0135 main.
- Independent dependent-price candidate derived from that exact tested bulk commit, provisional explicit per-batch original-price dependency rules; one generalized overload and legacy six-argument wrapper, same canonical writer/lock/authorization/constraint/outbox, fixed or percentage from rounded new original amount, no new relation or stored policy, no cycles or cross-variant/tenant source, all-or-none and desired-state replay. Explicit rule map, not automatic persistent dependency; tiered pricing still unsupported. New acceptance and prior regression CI required. No final financial policy or numbered migration reserved; 23/27/7 unchanged. PR #90 CI 47665983075 still running on last observation. No production/legacy access.


## FIX-DEPENDENT-PRICE-SQL-ASSEMBLY — 2026-12-06
- Exact candidate 833802ba5fd88157743e802b7bb3035f3af20548 run 47666702364 failed targeted job 146136201091 at unterminated quoted string; populated bulk job succeeded, original bulk acceptance before candidate installation passed. Root cause: source assembly expanded replacement-pattern suffix into UUID regex, duplicating remaining body. Removed only accidental inserted suffix and restored exact regex end anchor/quote, one function body; acceptance and authorization unchanged. New targeted CI required. No merge or numbered ID; existing verified bulk candidate preserved. 23/27/7 unchanged. No production/legacy access.
