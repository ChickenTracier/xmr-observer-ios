# Upstream contracts

Inspected [Observer route handlers](https://git.gammaspectra.live/P2Pool/observer/src/commit/365f7f8c76d7e4d07ed0e2ba4e81a765d43faeb9/cmd/api/api.go), [public API documentation template](https://git.gammaspectra.live/P2Pool/observer/src/commit/365f7f8c76d7e4d07ed0e2ba4e81a765d43faeb9/cmd/web/views/api.qtpl), and [Observer dashboard calculations](https://git.gammaspectra.live/P2Pool/observer/src/commit/365f7f8c76d7e4d07ed0e2ba4e81a765d43faeb9/cmd/web/web.go). Live HTTP 200 JSON responses were inspected for pool info on Main, Mini and Nano and the six Nano routes below. The public miner used for inspection is omitted from this repository.

| Route | Contract |
| --- | --- |
| /api/pool_info | Side height, timestamp, difficulty, consensus block time, maximum window size, current window block count and weight, uncle penalty percent, current effort percent. Main tip, difficulty, block reward/base reward and coinbase unlock depth. |
| /api/miner_info/{address} | Numeric miner ID, optional public `alias`, and per-inclusion share counts. Unknown miners return 404 with JSON error of not_found. |
| /api/shares?miner=…&limit=… | Verified-chain normal and uncle rows. Template and main IDs, effective and side heights, timestamp, difficulty, inclusion, software ID/version and uncle_of for uncles. A limit applies without an offset cursor. |
| /api/side_blocks?miner=…&inclusion=0&limit=… | Orphaned share rows. Confirmed inclusion 0 on a nonempty public Nano request. |
| /api/side_blocks_in_window/{address}?from=…&window=… | Height-bounded verified-chain history. Bound the current query to the pool snapshot and use separate height windows for historical pages. Cap is consensus window × 28. The web miner dashboard checks side_height > tip − depth. |
| /api/payouts/{address}?limit=… | Newest payouts. Each contains coinbase_reward in atomic units, main and side heights, timestamp, main and coinbase IDs, and transaction and global output indexes. Source also provides from_timestamp or from_height, which override limit, and limit=0 for all. Use from_timestamp with overlap and guard response size. |
| /api/found_blocks?limit=… | Recent pool discoveries with nested main_block and side_height. Limit capped at 1000, without an offset cursor. |
| /api/main_block_by_height/{height} | Source returns an indexed main block or 404. An absent result alone cannot verify a reorganization. A different block ID at the same height is positive evidence. |
| /api/stats/difficulty | Source streams the sidechain difficulty history, sampled approximately hourly by height. This endpoint has no time cursor. |
| /proof/{main_id}/{coinbase_output_index} | Observer web proof route. It also accepts an address query for subaddresses. Source inspection verified the link contract. |

The stable accounting key is coinbase transaction ID plus its local output index. A global output index can move during reorganization. Observer includes a publicly reconstructible **transaction** key in some records. Clients discard it and never request wallet keys. An orphan's side height and wall-clock time are distinct from its later inclusion as an uncle. PPLNS boundaries can change with the chain tip and consensus window.

## XMRvsBeast

The public /p2pool/stats returned HTTP 200 with a JSON object even though the response did not declare a JSON content type. The observed keys include time_remain, bonus_hr, donate_hr, donate_miners, donate_workers, players, players_round, winner (abbreviated), round_type, and presentation strings. Hashrate fields are displayed as provider values unless units are verified. Abbreviated winners are insufficient for attributing a win to a wallet.

Both /cgi-bin/p2pool_bonus_history_api.cgi and /cgi-bin/p2pool_bonus_history_log_api.cgi returned HTTP 422 with plain text `ERROR: Wallet Address Not Registered` for a public Observer address. The registered-wallet success schema, server-reported eligibility, and wallet-specific bonus details remain unverified. The client preserves successful textual history as provider output and does not derive eligibility, wins, or bonus events from unverified fields.

The [consensus implementation at v5.0.7](https://git.gammaspectra.live/P2Pool/consensus/src/tag/v5.0.7/p2pool/sidechain/utils.go) confirms that the PPLNS window is bounded by both consensus depth and dynamic weight. The uncle penalty is integer floor(weight × percent / 100) and is transferred to the including share. The dashboard uses Observer's current window depth, tip, nested uncle rows and total weight. The result is a snapshot estimate, especially near the dynamic window edge.

The [raffle FAQ](https://xmrvsbeast.com/p2pool/faq.html) names the two miner history routes without publishing their success schema. The public [round page](https://xmrvsbeast.com/p2pool/) presents bonus and donation hashrate in kH/s. Provider values remain visible in the app because the stats endpoint does not specify units in the payload.


The Nano `/api/shares` list yielded a publicly advertised miner alias. A live `/api/miner_info/{address}` query for that miner returned an `alias` field. The App gives a local nickname precedence, then falls back to observed aliases in Main, Mini, Nano order. The source and test data contain no real wallet address from this check.

The same public address returned the documented plain-text registration error on both raffle history endpoints. The history UI can render bounded JSON records, JSON-lines, delimited records and timestamp-prefixed log lines. These formats are covered with synthetic fixtures. No schema for a registered live address was assumed. The rules cards follow the [official pool description](https://github.com/SChernykh/p2pool#how-pplns-works), [raffle rules](https://xmrvsbeast.com/p2pool/rules.html) and [raffle FAQ](https://xmrvsbeast.com/p2pool/faq.html).
