# Flying quality key figures of the bundled aircraft

One record per aircraft in the format agreed with da3Dalus, made by
`uv run python -m importer.flying_qualities --key-figures <document.airplane.json>`.
`geometry_sha256` is null; the table names the document each record was computed from (`aero_kernel/reference` in da3Dalus, SHA-256 of the file).
`estimated_inputs` of every figure says what it hangs on that is not known, `sensitivity` what 30 % less and more inertia changes.
`elevator_deflection_deg` in the conditions of the pitch accelerations at full elevator is the largest deflection used, trailing edge down positive.

| aircraft | mass kg | span m | mean chord m | wing area m2 | speed m/s | estimated inputs | figures | document SHA-256 |
|---|---|---|---|---|---|---|---|---|
| [A6M2_ZERO](a6m2_zero.json) | 0.36 | 0.746 | 0.1341 | 0.09479 | 11.15 | control_effectiveness, inertia, propulsion | 22 | `c6380c96857de22995d547d34bb1f1f8da0b6fa7474bc1c1b3aaf447d96a3aac` |
| [ALBATROS_4](albatros_4.json) | 5 | 4.063 | 0.2942 | 1.131 | 12.03 | control_effectiveness, inertia, propulsion | 23 | `070c6e4ace48a35b6b3ecb635029bd685d96dba5fe58daedcad455eb3e9cfd5e` |
| [AVISTAR_ELITE](avistar_elite.json) | 3.7 | 1.587 | 0.2371 | 0.3764 | 17.94 | control_effectiveness, inertia, landing_gear | 26 | `caf84a6423b14a7d614b4458b91e093d26bb61ad966839945a6dbb8f2f04952e` |
| [BARRACUDA](barracuda.json) | 1.54 | 2.445 | 0.1642 | 0.4022 | 11.2 | control_effectiveness, inertia, propulsion | 21 | `51c203ce2edc4ac9da08962d35909b82dc441fa6d80da2f4538749e7f2a061f0` |
| [BF109_E](bf109_e.json) | 0.36 | 0.7477 | 0.1341 | 0.09572 | 11.1 | control_effectiveness, inertia, landing_gear, propulsion | 23 | `eec109275e1b52c75614673211020079d17cc091856dffa0cbde9025f6b10306` |
| [CLOUD_NINER](cloud_niner.json) | 2.95 | 1.797 | 0.3262 | 0.5834 | 12.87 | control_effectiveness, inertia, landing_gear, mass, propulsion | 24 | `c79c84b3e3af551076439a55331d6469bc237cc42a732eb5fb7bcc71f40885b7` |
| [D520_DEWOITINE](d520_dewoitine.json) | 0.36 | 0.746 | 0.134 | 0.09476 | 11.15 | control_effectiveness, inertia, propulsion | 23 | `42d4b578b21e99f4b875f31e363a87666e7528864614e96f32fc3440f823cf0c` |
| [DARDO](dardo.json) | 1.35 | 1.927 | 0.1958 | 0.3694 | 10.94 | control_effectiveness, inertia, propulsion | 21 | `ab6e450d7685e75c5a447fa44c3bc28841e8595ca37d5eac70df92f4cf2c26f9` |
| [ESTRELA](estrela.json) | 1.7 | 1.018 | 0.2273 | 0.2315 | 15.51 | control_effectiveness, inertia, landing_gear, propulsion | 23 | `5a73e608c60ccbbc45076ec0b22a4ab9ad02f0703da2884085bd0304ddbc2ead` |
| [EXTRA_300_EP](extra_300_ep.json) | 0.75 | 1.041 | 0.1899 | 0.192 | 11.31 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `2f1476183e43411e714c7e31399e98507c322093ee39148773f278c7e661a8d2` |
| [F3A_COMPETICION](f3a_competicion.json) | 4.7 | 1.948 | 0.3734 | 0.676 | 15.09 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `899f619f911aa17a7faa3fef8483ecac66b2f99e2eb88624fdfa93ef038c86ec` |
| [FORCE_5](force_5.json) | 1.22 | 2.493 | 0.23 | 0.572 | 8.357 | control_effectiveness, inertia, propulsion | 21 | `e9606282a9af213aa342714a3d079bee8f6ec3e01300a52523939617526a341b` |
| [FORCE_FOUR](force_four.json) | 0.68 | 1.547 | 0.1176 | 0.1797 | 11.13 | control_effectiveness, inertia, propulsion | 19 | `d2c127480884a18496b78ab87f9ca8ed9546aabdac65fbc9acd5035aa1f7f03d` |
| [FW190_A8](fw190_a8.json) | 0.35 | 0.7482 | 0.1342 | 0.09578 | 10.94 | control_effectiveness, inertia, propulsion | 23 | `fd9aea8b1c70e9c7f963cd3b89a1c8ffed1c2d1c5db630e2ecbe4b3ba4e97310` |
| [GEE_BEE_R3](gee_bee_r3.json) | 12 | 2.64 | 0.5167 | 1.287 | 17.47 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `4a2355d6948cb9670e914efafb7cd0d5aba261d6b21670d1ed70db16014b653b` |
| [KASTAWAY](kastaway.json) | 0.65 | 1.449 | 0.1671 | 0.244 | 9.34 | control_effectiveness, inertia, propulsion | 19 | `5e73c15b0e2112514a96a1776fdd7a2fa6315d827d5b9924e582acde16825739` |
| [MAGNUM_60](magnum_60.json) | 2.95 | 1.785 | 0.2986 | 0.5281 | 13.53 | control_effectiveness, inertia, landing_gear, mass, propulsion | 26 | `2c01b78937e9c1899fbb304f2170ca9ec960fd917fc74eb63ebdeb65280d34dd` |
| [ME_163B](me_163b.json) | 3.18 | 1.551 | 0.3285 | 0.4789 | 14.75 | control_effectiveness, control_travel, inertia, landing_gear, propulsion | 21 | `427f78548046a2dd1e218d1d19c9de8521e316f41949bb583917bc2701772ae0` |
| [MILES_MAGISTER](miles_magister.json) | 0.36 | 0.7446 | 0.1123 | 0.08157 | 12.02 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `c2e6ebf35b846bc0630ca119110645e8ffe15e862760060934ddb5368b68ff9b` |
| [MINI_FUNTANA](mini_funtana.json) | 0.539 | 0.9398 | 0.2281 | 0.2097 | 9.175 | control_effectiveness, inertia, landing_gear, propulsion | 23 | `060a764fdffd54a06712463672a87768d45d1ad0bb30d91df6243926bb00a97f` |
| [P36_HAWK](p36_hawk.json) | 0.36 | 0.7624 | 0.1333 | 0.09531 | 11.12 | control_effectiveness, inertia, landing_gear, propulsion | 23 | `bb3c9777abfe06af7072e130d7c43914d75c3abba62c0d3311a73d7f479bd6a7` |
| [P39](p39.json) | 9.5 | 2.32 | 0.4594 | 1.006 | 17.59 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `2e05cedbb16e64830bb708f3245ab87308cdb1e1a1e5fa601ba645ecc6d20f21` |
| [RCM_FLYING_WING](rcm_flying_wing.json) | 1.2 | 1.109 | 0.2764 | 0.3004 | 11.44 | control_effectiveness, inertia, landing_gear, mass | 25 | `35e9d6306ba0a033ea6103e318ad30aa570d0624d27ad9b3e5f430fb1aa4c333` |
| [RV-7](rv7.json) | 0.5 | 0.8183 | 0.183 | 0.1501 | 10.45 | control_effectiveness, inertia, landing_gear, mass, propulsion | 26 | `9d414b559fa29617ec57fa5056fc0a5e79a238e7310538648c71bf7a6789262c` |
| [SNOOPY](snoopy.json) | 1.47 | 3.184 | 0.1906 | 0.597 | 8.992 | control_effectiveness, inertia, propulsion | 21 | `e31fb1d39556768c708558c199e4c713772b4c8b21b6280a304828f91880399b` |
| [SONAS_40](sonas_40.json) | 2.1 | 1.416 | 0.2594 | 0.3637 | 13.75 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `85d688da73d37d72de584b1e3064490974ca1cba7815487841a4bd9c8e746ccf` |
| [SPIRIT_100](spirit_100.json) | 1.26 | 2.532 | 0.2451 | 0.6146 | 8.194 | control_effectiveness, inertia, propulsion | 20 | `09c944b62175ccbbd527a55815248f407fdb5756547befcfbb90a530d4fc05fc` |
| [SPRITE](sprite.json) | 1 | 0.9904 | 0.1933 | 0.1898 | 13.14 | control_effectiveness, inertia, landing_gear, propulsion | 26 | `193cbad81f3e3350bca97006c0ac4fb43e31e5135e0633c0dba1d70584902712` |
| [STING_RAY](sting_ray.json) | 2.95 | 1.721 | 0.2943 | 0.4912 | 14.02 | control_effectiveness, control_travel, inertia, landing_gear, propulsion | 26 | `1263ecb8ba1a232cc01e2ad5f430a5fb5839ed9b8df8d1b618e93fb15d29ff0e` |
| [SUPER_TRIDENT](super_trident.json) | 1.05 | 2.494 | 0.1677 | 0.4213 | 9.034 | control_effectiveness, inertia, propulsion | 17 | `4ffa6612c01404d32ce73fc9ec9a9dc6a8d0da08f90c2416d73e0de3b877f4ff` |
| [ULTRA_MINI_STICK](ultra_mini_stick.json) | 0.35 | 0.8313 | 0.1859 | 0.1504 | 8.73 | control_effectiveness, inertia, landing_gear, propulsion | 23 | `f18354d5c4abaf277dfae5365ac040279266d11f9cd0dc1a3749a4d24cc52810` |
| [ULTRA_STICK_120](ultra_stick_120.json) | 8.95 | 1.93 | 0.4057 | 0.7833 | 19.34 | control_effectiveness, control_travel, landing_gear | 26 | `9c473d2dcb01208173e66de4faa8bff4814500011d0bb2a0eb1efe887e9bdcb9` |
| [WIESEL](wiesel.json) | 0.625 | 0.9098 | 0.1626 | 0.1405 | 12.07 | control_effectiveness, inertia, landing_gear, mass, propulsion | 26 | `ca57dd9eccfd7fe4d24f89fa6c70a691f874b233243587c5cd4f91c5c8a12188` |
| [WINDFREAK](windfreak.json) | 2.6 | 2.485 | 0.3651 | 0.9068 | 9.69 | control_effectiveness, inertia, propulsion | 22 | `bddfe00c24461e4c7afda01c724a81ad83fd9395b2ab46b45de45bf21324abc4` |
| [WRISTOCRAT](wristocrat.json) | 0.34 | 1.426 | 0.1476 | 0.2127 | 7.236 | control_effectiveness, inertia, propulsion | 21 | `cc783acd552f59ab909715b48e000fcde030743e5ecc4cccef72b01988fb842d` |

BRYAN is left out: its confirmed record comes from the document with the masses of its parts, which is not in that folder.
LITTLE_PLANK_III is left out: with the centre of gravity and the elevon travel of its plan (40 deg up, 20 deg down) the pilot of the flyability check cannot hold it, so it is not among the aircraft of the simulation.
