# Little Noah: passives, perks, items, skills, economy and loot

Extracted from the game's own data (`GameDatabase` in the StreamingAssets bundles, with English names from `StreamingAssets/loc/en`). Item names are the in-game English names. The meanings in the first section are read from the internal names, not from the game's text, so treat them as educated guesses.

**How to read the effects.** Each effect is written as `PassiveType value`. Values are the raw numbers in the data; most stat values are percentages. Extra notes:

- `per FireElementNum` and similar: the value is multiplied by how many items of that element you carry.
- `1:12/2:12 (by count)`: the value depends on how many you have (count:value).
- `[on Hit, DistanceLess 3]`: the effect only fires on that trigger and condition.

## Contents

1. [Passive effect types](#passive-effect-types)
2. [Perks](#perks)
3. [Accessories](#accessories)
4. [Statues](#statues)
5. [Crystals](#crystals)
6. [Lilliputs: skills and abilities](#lilliputs-skills-and-abilities)
7. [Affection bonuses](#affection-bonuses)
8. [Skins](#skins)
9. [Economy and loot](#economy-and-loot)

## Passive effect types

All 132 passive effect types (BattlePassiveType), with what uses them. Types with no users are in the code but no item, perk or Lilliput in this version uses them.

| # | Type | Meaning (guessed) | Used by |
|---:|---|---|---|
| 0 | `Hp` | Max HP (flat) | 9: HP Boost I (perk), HP Boost II (perk), HP Boost III (perk), HP Boost IV (perk), ... |
| 1 | `Atk` | Attack | - |
| 2 | `AddFeverStock` | Extra Fever stock | - |
| 3 | `AddTelepNum` | Extra Aether Thrust charges | Extra Aether Thrust (perk) |
| 4 | `HpRate` | Max HP (%) | 11: Life Brooch I (accessory), Life Brooch II (accessory), Life Brooch III (accessory), Hunter's Moonstone (accessory), ... |
| 5 | `DealtDamage` | Damage dealt up | 18: ATK Boost I (perk), ATK Boost II (perk), ATK Boost III (perk), ATK Boost IV (perk), ... |
| 6 | `TakenDamage` | Damage taken (negative = less) | 10: Durable Brooch I (accessory), Durable Brooch II (accessory), Durable Brooch III (accessory), Hunter's Diamond (accessory), ... |
| 7 | `NormalDamage` | Normal damage | - |
| 8 | `FireDamage` | Fire damage | 13: Fire Whiz I (perk), Fire Whiz II (perk), Inferno Ring I (accessory), Inferno Ring II (accessory), ... |
| 9 | `IceDamage` | Ice damage | 14: Ice Whiz I (perk), Ice Whiz II (perk), Blizzard Ring I (accessory), Blizzard Ring II (accessory), ... |
| 10 | `WindDamage` | Wind damage | 14: Wind Whiz I (perk), Wind Whiz II (perk), Tempest Ring I (accessory), Tempest Ring II (accessory), ... |
| 11 | `NormalAtkPower` | Normal attack power | 15: Bronze Huey Statue (statue), Silver Huey Statue (statue), Gold Huey Statue (statue), Spike S (Lilliput), ... |
| 12 | `FireAtkPower` | Fire attack power | 18: Mighty Bracelet I (accessory), Mighty Bracelet II (accessory), Mighty Bracelet III (accessory), Mighty Bracelet + (accessory), ... |
| 13 | `IceAtkPower` | Ice attack power | 11: Bronze Huey Statue (statue), Silver Huey Statue (statue), Gold Huey Statue (statue), Spike S (Lilliput), ... |
| 14 | `WindAtkPower` | Wind attack power | 14: Bronze Huey Statue (statue), Silver Huey Statue (statue), Gold Huey Statue (statue), Spike S (Lilliput), ... |
| 15 | `NormalUniqAtkPower` | Normal skill power | 12: Bronze Lionel Statue (statue), Silver Lionel Statue (statue), Gold Lionel Statue (statue), Drake S (Lilliput), ... |
| 16 | `FireUniqAtkPower` | Fire skill power | 19: Fierce Bracelet I (accessory), Fierce Bracelet II (accessory), Fierce Bracelet III (accessory), Fierce Bracelet + (accessory), ... |
| 17 | `IceUniqAtkPower` | Ice skill power | 6: Bronze Lionel Statue (statue), Silver Lionel Statue (statue), Gold Lionel Statue (statue), Drake S (Lilliput), ... |
| 18 | `WindUniqAtkPower` | Wind skill power | 9: Bronze Lionel Statue (statue), Silver Lionel Statue (statue), Gold Lionel Statue (statue), Drake S (Lilliput), ... |
| 19 | `NormalFeverAtkPower` | Normal Fever attack power | 10: Fury Bracelet I (accessory), Fury Bracelet II (accessory), Fury Bracelet III (accessory), Fury Bracelet + (accessory), ... |
| 20 | `FireFeverAtkPower` | Fire Fever attack power | 10: Fury Bracelet I (accessory), Fury Bracelet II (accessory), Fury Bracelet III (accessory), Fury Bracelet + (accessory), ... |
| 21 | `IceFeverAtkPower` | Ice Fever attack power | 10: Fury Bracelet I (accessory), Fury Bracelet II (accessory), Fury Bracelet III (accessory), Fury Bracelet + (accessory), ... |
| 22 | `WindFeverAtkPower` | Wind Fever attack power | 10: Fury Bracelet I (accessory), Fury Bracelet II (accessory), Fury Bracelet III (accessory), Fury Bracelet + (accessory), ... |
| 23 | `NormalCritical` | Normal crit chance | 7: Wicked Stitches (accessory), Triptrap S (Lilliput), Queen S (Lilliput), Sparrow (affection), ... |
| 24 | `FireCritical` | Fire crit chance | Wicked Stitches (accessory), Triptrap S (Lilliput), Queen S (Lilliput) |
| 25 | `IceCritical` | Ice crit chance | 17: Critical Bracelet I (accessory), Critical Bracelet II (accessory), Critical Bracelet III (accessory), Critical Bracelet + (accessory), ... |
| 26 | `WindCritical` | Wind crit chance | Wicked Stitches (accessory), Triptrap S (Lilliput), Queen S (Lilliput) |
| 27 | `NormalCriticalDamage` | Normal crit damage | 7: Bronze Freya Statue (statue), Silver Freya Statue (statue), Gold Freya Statue (statue), Frostgrace Dancer Noah (skin), ... |
| 28 | `FireCriticalDamage` | Fire crit damage | 7: Bronze Freya Statue (statue), Silver Freya Statue (statue), Gold Freya Statue (statue), Frostgrace Dancer Noah (skin), ... |
| 29 | `IceCriticalDamage` | Ice crit damage | 20: Dire Bracelet I (accessory), Dire Bracelet II (accessory), Dire Bracelet III (accessory), Dire Bracelet + (accessory), ... |
| 30 | `WindCriticalDamage` | Wind crit damage | 7: Bronze Freya Statue (statue), Silver Freya Statue (statue), Gold Freya Statue (statue), Frostgrace Dancer Noah (skin), ... |
| 31 | `NormalFever` | Normal Fever gain | 6: Peck S (Lilliput), Heidi S (Lilliput), Makeway (affection), Firehouse (affection), ... |
| 32 | `FireFever` | Fire Fever gain | 10: Peck S (Lilliput), Heidi S (Lilliput), Buzz (affection), Spike (affection), ... |
| 33 | `IceFever` | Ice Fever gain | 5: Peck S (Lilliput), Heidi S (Lilliput), Reaper (affection), Triptrap (affection), ... |
| 34 | `WindFever` | Wind Fever gain | 18: Zeal Bracelet I (accessory), Zeal Bracelet II (accessory), Zeal Bracelet III (accessory), Zeal Bracelet + (accessory), ... |
| 35 | `HealUp` | Healing received up | - |
| 36 | `ResistNormal` | Normal resistance | - |
| 37 | `ResistFire` | Fire resistance | 6: Flame Heart (perk), Igniguard Ring I (accessory), Igniguard Ring II (accessory), Igniguard Ring III (accessory), ... |
| 38 | `ResistIce` | Ice resistance | 6: Frozen Heart (perk), Glaciguard Ring I (accessory), Glaciguard Ring II (accessory), Glaciguard Ring III (accessory), ... |
| 39 | `ResistWind` | Wind resistance | 6: Stormy Heart (perk), Aeroguard Ring I (accessory), Aeroguard Ring II (accessory), Aeroguard Ring III (accessory), ... |
| 40 | `ResistBurn` | Burn resistance | Scaldguard Earring I (accessory), Scaldguard Earring II (accessory), Scaldguard Earring III (accessory) |
| 41 | `ResistFreeze` | Freeze resistance | Frostguard Earring I (accessory), Frostguard Earring II (accessory), Frostguard Earring III (accessory) |
| 42 | `ResistSlow` | Slow resistance | Windguard Earring I (accessory), Windguard Earring II (accessory), Windguard Earring III (accessory) |
| 43 | `ResistPoison` | Poison resistance | - |
| 44 | `ResistParalysis` | Paralysis resistance | - |
| 45 | `ResistCurse` | Curse resistance | - |
| 46 | `ResistStun` | Stun resistance | - |
| 47 | `Continue` | Extra life (revive) | Revival (perk), Resurrection Doll (accessory), Gold Noah & Zipper Statue (statue) |
| 48 | `AddPotionMax` | More potion slots | Potions (perk), More Potions I (perk), More Potions II (perk), More Potions III (perk) |
| 49 | `AddRecoverPotion` | Potions refill | 10: Potion Refinement I (perk), Potion Refinement II (perk), Potion Refinement III (perk), Potion Refinement IV (perk), ... |
| 50 | `GoldUp` | More gold | 8: Hunter's Topaz (accessory), Fortune's Coin (accessory), Bronze Rascal Statue (statue), Silver Rascal Statue (statue), ... |
| 51 | `ManaUp` | More mana | Hunter's Lapis Lazuli (accessory), Mystical Goblet (accessory), Victoria S (Lilliput) |
| 52 | `Jump` | Extra jump | Springy Anklet (accessory), White Mage Noah (skin), Zipper (skin) |
| 53 | `StatusEffect` | Applies a status effect | - |
| 54 | `AddStatueMax` | More statue pedestals | Extra Pedestal I (perk), Extra Pedestal II (perk), Extra Pedestal III (perk), Extra Pedestal IV (perk) |
| 55 | `AddAllySlot` | Extra Lilliput slot | - |
| 56 | `AddAllySlotB` | Extra Lilliput slot (B) | - |
| 57 | `AddAllySlotC` | Extra Lilliput slot (C) | Skill Limit Increase (perk) |
| 58 | `MoveSpeed` | Move speed | 5: Swiftest Boots (accessory), Ruler of the Racetrack Noah (skin), Zipper (skin), Sparrow S (Lilliput), ... |
| 59 | `DrainRateUp` | Lifesteal rate | Claire S (Lilliput), Bramwell S (Lilliput) |
| 60 | `DrainMaxRateUp` | Lifesteal cap | Claire S (Lilliput), Bramwell S (Lilliput) |
| 61 | `DeathAtkRateUp` | Attack up at low HP | Lionel S (Lilliput), Felicity S (Lilliput) |
| 62 | `SkillStun` | Skills stun | Kunoichi S (Lilliput), Reaper S (Lilliput) |
| 63 | `FireBullet01` | Fires a fire bolt | Pyroblast Charm I (accessory), Pyroblast Charm II (accessory), Pyroblast Charm III (accessory) |
| 64 | `IceBullet01` | Fires an ice bolt | Cryoblast Charm I (accessory), Cryoblast Charm II (accessory), Cryoblast Charm III (accessory) |
| 65 | `WindBullet01` | Fires a wind bolt | Aeroblast Charm I (accessory), Aeroblast Charm II (accessory), Aeroblast Charm III (accessory) |
| 66 | `Lightning01` | Lightning strike | Thunderbolt Amulet I (accessory), Thunderbolt Amulet II (accessory), Thunderbolt Amulet III (accessory) |
| 67 | `Explode01` | Explosion | Combustion Amulet I (accessory), Combustion Amulet II (accessory), Combustion Amulet III (accessory) |
| 68 | `Icicle01` | Icicles | Icicle Amulet I (accessory), Icicle Amulet II (accessory), Icicle Amulet III (accessory) |
| 69 | `BurningDash01` | Fire trail when dashing | Blazing Talisman I (accessory), Blazing Talisman II (accessory), Blazing Talisman III (accessory) |
| 70 | `IcyRoad01` | Ice trail | Glacial Talisman I (accessory), Glacial Talisman II (accessory), Glacial Talisman III (accessory) |
| 71 | `LightingBall01` | Lightning ball | Charged Talisman I (accessory), Charged Talisman II (accessory), Charged Talisman III (accessory) |
| 72 | `PassiveAtkPower` | Power of passive attacks | 12: Hunter's Moonstone (accessory), Hunter's Opal (accessory), Hunter's Diamond (accessory), Hunter's Ruby (accessory), ... |
| 73 | `ClearHeal` | Heal on room clear | Serenity Bandage (accessory) |
| 74 | `ClearRecover` | Recover on room clear | - |
| 75 | `ClearFeaver` | Fever on room clear | Resolute Lantern (accessory) |
| 76 | `PotionRecover` | Potion heals more | Panacea Bandage (accessory) |
| 77 | `EnterStunRate` | Stun enemies on room entry | Sleepy Tiara (accessory) |
| 78 | `DefeatHeal` | Heal on kill | - |
| 79 | `DefeatRecover` | Recover on kill | Remedy Bandage (accessory) |
| 80 | `GetAccessaryHeal` | Heal on accessory pickup | Bronze Kunoichi Statue (statue), Silver Kunoichi Statue (statue), Gold Kunoichi Statue (statue) |
| 81 | `GetAllyHeal` | Heal on Lilliput pickup | Bronze Claire Statue (statue), Silver Claire Statue (statue), Gold Claire Statue (statue) |
| 82 | `NoHitDash` | Bonus for dodging without being hit | Dashing Scarf (accessory) |
| 83 | `NoHitDashWithTime` | Timed dodge bonus | Zipper (skin) |
| 84 | `Tech` | Tech (recovery move) | Bounceback (perk) |
| 85 | `NoHitTech` | Bonus for clean tech | Bounceback (perk) |
| 86 | `Telep` | Aether Thrust | Aether Thrust (perk) |
| 87 | `OpenMap` | Reveals the map | All-Seeing Compass (accessory) |
| 88 | `ManaDropRate` | Mana drop chance | - |
| 89 | `ManaDrop` | Mana drop amount | - |
| 90 | `ConvertManaUp` | More mana from converting items | Bronze Victoria Statue (statue), Silver Victoria Statue (statue), Gold Victoria Statue (statue), Stormwroth Maid Noah (skin) |
| 91 | `AddItemTresureNoDamge` | Treasure for a no-damage room | Scavenger's Coin (accessory) |
| 92 | `AddItemTresureHalfDamge` | Treasure for a low-damage room | Plucky Herb Pot (accessory) |
| 93 | `CoolDown` | Skill cooldown | 33: Hunter's Amethyst (accessory), Dimensional Hourglass (accessory), Bronze Drake Statue (statue), Silver Drake Statue (statue), ... |
| 94 | `StatusEffectRankFire` | Fire ailment strength | Burning Barrette (accessory) |
| 95 | `StatusEffectRankIce` | Ice ailment strength | Freezing Barrette (accessory) |
| 96 | `StatusEffectRankWind` | Wind ailment strength | Breezy Barrette (accessory) |
| 97 | `StatusEffectRateFire` | Fire ailment chance | Scalding Earring I (accessory), Scalding Earring II (accessory), Scalding Earring III (accessory) |
| 98 | `StatusEffectRateIce` | Ice ailment chance | Frostbite Earring I (accessory), Frostbite Earring II (accessory), Frostbite Earring III (accessory) |
| 99 | `StatusEffectRateWind` | Wind ailment chance | Windscar Earring I (accessory), Windscar Earring II (accessory), Windscar Earring III (accessory) |
| 100 | `StatusEffectTimeFire` | Fire ailment duration | - |
| 101 | `StatusEffectTimeIce` | Ice ailment duration | Frozen Clip (accessory) |
| 102 | `StatusEffectTimeWind` | Wind ailment duration | - |
| 103 | `StatusEffectFireDamge` | Burn damage | Scorched Clip (accessory) |
| 104 | `StatusEffectIceSlow` | Freeze slow | - |
| 105 | `StatusEffectWindDeBuf` | Wind debuff | Cursed Clip (accessory) |
| 106 | `ResistStatusEffectTimeFire` | Shorter Fire ailments | - |
| 107 | `ResistStatusEffectTimeIce` | Shorter Ice ailments | - |
| 108 | `ResistStatusEffectTimeWind` | Shorter Wind ailments | - |
| 109 | `ResistStatusEffectTimeStun` | Shorter Stun ailments | - |
| 110 | `Guts` | Survive a lethal hit | Resilient Corsage (accessory) |
| 111 | `DamageOne` | Some hits deal only 1 damage | Vajra Corsage (accessory) |
| 112 | `RegistGimicDamage` | Less trap damage | Vigilant Corsage (accessory) |
| 113 | `DiscountShop` | Shop discount | Bronze Trey Statue (statue), Silver Trey Statue (statue), Gold Trey Statue (statue) |
| 114 | `GetInitItem` | Start with items | Silver Treasure Chest Statue (statue), Gold Treasure Chest Statue (statue) |
| 115 | `AddRommTreasure` | Extra treasure rooms | - |
| 116 | `AddRommAlcSmn` | Extra Lilliput alchemy rooms | - |
| 117 | `AddRommAlcAcc` | Extra accessory alchemy rooms | - |
| 118 | `AddRommCrystal` | Extra crystal rooms | - |
| 119 | `ReleaseStageAttribute` | Removes a stage modifier | Gate Effects (perk) |
| 120 | `DeadExplode01` | Enemies explode on death | Conflagrant Regalia (accessory) |
| 121 | `IceWall01` | Ice wall | Crystalline Regalia (accessory) |
| 122 | `ChainLightning01` | Chain lightning | Fulminous Regalia (accessory) |
| 123 | `KeepGold` | Keep gold | Trusty Piggy Bank (accessory) |
| 124 | `DiscountShopEvery` | Shop discount (every shop) | Master Merchant's Turban (accessory) |
| 125 | `TelepCoolDown` | Aether Thrust cooldown | Gold Zipper Statue (statue), Zipper (skin) |
| 126 | `AddComet01` | Comet | Meteorite Emblem (accessory) |
| 127 | `AddBlizzard01` | Blizzard | Blizzard Emblem (accessory) |
| 128 | `AddDischarge01` | Discharge | Electroshock Emblem (accessory) |
| 129 | `TelepAfterDamage` | Aether Thrust after being hit | Swift Combat Boots (accessory) |
| 130 | `ForceReaction` | Forces a hit reaction | Treacherous Gloves (accessory) |
| 131 | `EnemyHPRate` | Enemy HP | Gold Noah Little Statue (statue) |

Passive sources in the code (`AddPassiveType`): Chara, Perk, Accessory, Ally (Lilliput), Crystal, Statue, Skin, Dearness (affection).

## Perks

92 perks, bought with mana in town. Grouped by facility.

### Basic Facilities

#### Core Emblem

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Potions | 100 | Available | `AddPotionMax` 1 |
| Aether Thrust | 400 | Repair Core Emblem 1 time | `Telep` 1 |
| Skill Limit Increase | 800 | Repair Core Emblem 2 times | `AddAllySlotC` 1 |
| Bounceback | 1500 | Repair Core Emblem 3 times | `Tech` 1; `NoHitTech` |
| Extra Aether Thrust | 2000 | Repair Core Emblem 4 times | `AddTelepNum` 1 |

#### Tree of Life

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| HP Boost I | 200 | Available | `Hp` 20 |
| HP Boost II | 600 | Repair Tree of Life 1 time | `Hp` 20 |
| HP Boost III | 1200 | Repair Tree of Life 2 times | `Hp` 20 |
| HP Boost IV | 3000 | Repair Tree of Life 3 times | `Hp` 20 |
| HP Boost V | 6000 | Repair Tree of Life 4 times | `Hp` 20 |

#### Battle Flag

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| ATK Boost I | 200 | Available | `DealtDamage` 20 |
| ATK Boost II | 600 | Repair Battle Flag 1 time | `DealtDamage` 20 |
| ATK Boost III | 1200 | Repair Battle Flag 2 times | `DealtDamage` 20 |
| ATK Boost IV | 3000 | Repair Battle Flag 3 times | `DealtDamage` 20 |
| ATK Boost V | 6000 | Repair Battle Flag 4 times | `DealtDamage` 20 |

#### Research Archives

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Gate Effects | 300 | Repair Core Emblem 1 time | `ReleaseStageAttribute` 1 |
| Potion Cache | 1000 | Repair Research Archives 1 time | No passive (unlocks it) |
| Extra Lilliput Cauldron | 2000 | Repair Research Archives 2 times | No passive (unlocks it) |
| Revival | 5000 | Repair Research Archives 3 times | `Continue` 1 |

#### Lilliput House

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Lilliput: Tristan | 400 | Repair Lilliput House 1 time | No passive (unlocks it) |
| Lilliput: Reaper | 400 | Repair Core Emblem 3 times | No passive (unlocks it) |
| Lilliput: Jack | 600 | Repair Lilliput House 4 times Defeat Jack | No passive (unlocks it) |
| Lilliput: Queen | 600 | Repair Lilliput House 3 times Defeat Queen | No passive (unlocks it) |
| Lilliput: King | 600 | Repair Lilliput House 2 times Defeat King | No passive (unlocks it) |

### Production Facilities

#### Gold Cocco

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Gold Cocco Nest | 400 | Repair Core Emblem 1 time | No passive (unlocks it) |
| Gold Cocco Boost I | 1500 | Repair Gold Cocco 1 time | No passive (unlocks it) |
| Gold Cocco Boost II | 4000 | Repair Gold Cocco 2 times | No passive (unlocks it) |

#### Globlet

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Globlet Alchemy | 600 | Repair Core Emblem 2 times | No passive (unlocks it) |
| Globlet Boost I | 2000 | Repair Globlet 1 time | No passive (unlocks it) |
| Globlet Boost II | 5000 | Repair Globlet 2 times | No passive (unlocks it) |

#### Flower Bed

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Potion Refinement I | 400 | Repair Core Emblem 1 time | `AddRecoverPotion` 5 |
| Potion Refinement II | 1000 | Repair Flower Bed 1 time | `AddRecoverPotion` 5 |
| Potion Refinement III | 3000 | Repair Flower Bed 2 times | `AddRecoverPotion` 5 |
| Potion Refinement IV | 6000 | Repair Flower Bed 3 times | `AddRecoverPotion` 5 |

#### Herb Garden

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| More Potions I | 800 | Repair Core Emblem 2 times | `AddPotionMax` 1 |
| More Potions II | 2500 | Repair Herb Garden 1 time | `AddPotionMax` 1 |
| More Potions III | 6000 | Repair Herb Garden 2 times | `AddPotionMax` 1 |

### Booster Facilities

#### Statue Pedestals

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Extra Pedestal I | 500 | Repair Core Emblem 2 times | `AddStatueMax` 1 |
| Extra Pedestal II | 1500 | Repair Statue Pedestals 1 time | `AddStatueMax` 1 |
| Extra Pedestal III | 3000 | Repair Statue Pedestals 2 times | `AddStatueMax` 1 |
| Extra Pedestal IV | 6000 | Repair Statue Pedestals 3 times | `AddStatueMax` 1 |

#### Brazier

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Flame Heart | 500 | Repair Core Emblem 4 times | `ResistFire` 10 |
| Fire Whiz I | 1000 | Repair Brazier 1 time | `FireDamage` 10 |
| Fire Whiz II | 2000 | Repair Brazier 2 times | `FireDamage` 20 |

#### Fountain

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Frozen Heart | 500 | Repair Core Emblem 4 times | `ResistIce` 10 |
| Ice Whiz I | 1000 | Repair Fountain 1 time | `IceDamage` 10 |
| Ice Whiz II | 2000 | Repair Fountain 2 times | `IceDamage` 20 |

#### Windmill

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Stormy Heart | 500 | Repair Core Emblem 4 times | `ResistWind` 10 |
| Wind Whiz I | 1000 | Repair Windmill 1 time | `WindDamage` 10 |
| Wind Whiz II | 2000 | Repair Windmill 2 times | `WindDamage` 20 |

### Accessories

#### Fire Alchemy

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Unlock: Mighty Bracelet + | 300 | Repair Core Emblem 3 times | Adds this accessory to the drop pool |
| Unlock: Igniguard Ring III | 300 | Repair Fire Alchemy forges 1 time | Adds this accessory to the drop pool |
| Unlock: Life Brooch III | 300 | Repair Fire Alchemy forges 2 times | Adds this accessory to the drop pool |
| Unlock: Fierce Bracelet + | 300 | Repair Fire Alchemy forges 3 times | Adds this accessory to the drop pool |
| Unlock: Inferno Ring + | 300 | Repair Fire Alchemy forges 4 times | Adds this accessory to the drop pool |

#### Ice Alchemy

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Unlock: Blizzard Ring + | 300 | Repair Ice Alchemy forges 4 times | Adds this accessory to the drop pool |
| Unlock: Dire Bracelet + | 300 | Repair Ice Alchemy forges 3 times | Adds this accessory to the drop pool |
| Unlock: Glaciguard Ring III | 300 | Repair Ice Alchemy forges 1 time | Adds this accessory to the drop pool |
| Unlock: Critical Bracelet + | 300 | Repair Core Emblem 3 times | Adds this accessory to the drop pool |
| Unlock: Vigor Brooch III | 300 | Repair Ice Alchemy forges 2 times | Adds this accessory to the drop pool |

#### Wind Alchemy

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Unlock: Zeal Bracelet + | 300 | Repair Core Emblem 3 times | Adds this accessory to the drop pool |
| Unlock: Aeroguard Ring III | 300 | Repair Wind Alchemy forges 1 time | Adds this accessory to the drop pool |
| Unlock: Durable Brooch III | 300 | Repair Wind Alchemy forges 2 times | Adds this accessory to the drop pool |
| Unlock: Fury Bracelet + | 300 | Repair Wind Alchemy forges 3 times | Adds this accessory to the drop pool |
| Unlock: Tempest Ring + | 300 | Repair Wind Alchemy forges 4 times | Adds this accessory to the drop pool |

#### Defensive Alchemy

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Unlock: Serenity Bandage | 400 | Repair Core Emblem 4 times | Adds this accessory to the drop pool |
| Unlock: Plucky Herb Pot | 400 | Repair Defensive Alchemy forges 1 time | Adds this accessory to the drop pool |
| Unlock: Vajra Corsage | 400 | Repair Defensive Alchemy forges 2 times | Adds this accessory to the drop pool |
| Unlock: Dashing Scarf | 400 | Repair Defensive Alchemy forges 3 times | Adds this accessory to the drop pool |
| Unlock: Resurrection Doll | 400 | Repair Defensive Alchemy forges 4 times | Adds this accessory to the drop pool |

#### Offensive Alchemy

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Unlock: Wicked Stitches | 500 | Repair Offensive Alchemy forges 3 times | Adds this accessory to the drop pool |
| Unlock: Dimensional Hourglass | 500 | Repair Offensive Alchemy forges 2 times | Adds this accessory to the drop pool |
| Unlock: Sleepy Tiara | 500 | Repair Offensive Alchemy forges 4 times | Adds this accessory to the drop pool |
| Unlock: Springy Anklet | 500 | Repair Core Emblem to completion | Adds this accessory to the drop pool |
| Unlock: Swiftest Boots | 500 | Repair Offensive Alchemy forges 1 time | Adds this accessory to the drop pool |

### Other perks

#### Unlocked by events and rewards

| Perk | Mana | Unlocks after | Effect |
|---|---:|---|---|
| Electroshock Emblem | 0 |  | No passive (unlocks it) |
| Blizzard Emblem | 0 |  | No passive (unlocks it) |
| Meteorite Emblem | 0 |  | No passive (unlocks it) |
| Trusty Piggy Bank | 0 |  | No passive (unlocks it) |
| Master Merchant's Turban | 0 |  | No passive (unlocks it) |
| Fulminous Regalia | 0 |  | No passive (unlocks it) |
| Crystalline Regalia | 0 |  | No passive (unlocks it) |
| Conflagrant Regalia | 0 |  | No passive (unlocks it) |
| Oceane | 0 |  | No passive (unlocks it) |
| Quickshot | 0 |  | No passive (unlocks it) |
| Goddess Amelie | 0 |  | No passive (unlocks it) |
| Pirate King Kidd | 0 |  | No passive (unlocks it) |
| Halvor | 0 |  | No passive (unlocks it) |
| Ace | 0 |  | No passive (unlocks it) |
| Treacherous Gloves | 0 |  | No passive (unlocks it) |
| Hanzo | 0 |  | No passive (unlocks it) |
| Swift Combat Boots | 0 |  | No passive (unlocks it) |

## Accessories

152 accessories. Rarity 1 to 3.

| Accessory | Rarity | Element | Effect |
|---|---:|---|---|
| Life Brooch I | 1 | Normal | `HpRate` 10 |
| Life Brooch II | 2 | Normal | `HpRate` 30 |
| Life Brooch III | 3 | Normal | `HpRate` 60 |
| Vigor Brooch I | 1 | Normal | `DealtDamage` 5 |
| Vigor Brooch II | 2 | Normal | `DealtDamage` 10 |
| Vigor Brooch III | 3 | Normal | `DealtDamage` 20 |
| Durable Brooch I | 1 | Normal | `TakenDamage` -3 |
| Durable Brooch II | 2 | Normal | `TakenDamage` -5 |
| Durable Brooch III | 3 | Normal | `TakenDamage` -7 |
| Mighty Bracelet I | 1 | Fire | `FireAtkPower` 10 |
| Mighty Bracelet II | 2 | Fire | `FireAtkPower` 20 |
| Mighty Bracelet III | 3 | Fire | `FireAtkPower` 30 |
| Mighty Bracelet + | 3 | Fire | `FireAtkPower` 10 per FireElementNum |
| Fierce Bracelet I | 1 | Fire | `FireUniqAtkPower` 10 |
| Fierce Bracelet II | 2 | Fire | `FireUniqAtkPower` 20 |
| Fierce Bracelet III | 3 | Fire | `FireUniqAtkPower` 30 |
| Fierce Bracelet + | 3 | Fire | `FireUniqAtkPower` 10 per FireElementNum |
| Critical Bracelet I | 1 | Ice | `IceCritical` 5 |
| Critical Bracelet II | 2 | Ice | `IceCritical` 10 |
| Critical Bracelet III | 3 | Ice | `IceCritical` 20 |
| Critical Bracelet + | 3 | Ice | `IceCritical` 5 per IceElementNum |
| Dire Bracelet I | 1 | Ice | `IceCriticalDamage` 10 |
| Dire Bracelet II | 2 | Ice | `IceCriticalDamage` 20 |
| Dire Bracelet III | 3 | Ice | `IceCriticalDamage` 30 |
| Dire Bracelet + | 3 | Ice | `IceCriticalDamage` 10 per IceElementNum |
| Zeal Bracelet I | 1 | Wind | `WindFever` 10 |
| Zeal Bracelet II | 2 | Wind | `WindFever` 20 |
| Zeal Bracelet III | 3 | Wind | `WindFever` 30 |
| Zeal Bracelet + | 3 | Wind | `WindFever` 10 per WindElementNum |
| Fury Bracelet I | 1 | Wind | `NormalFeverAtkPower` 30; `FireFeverAtkPower` 30; `IceFeverAtkPower` 30; `WindFeverAtkPower` 30 |
| Fury Bracelet II | 2 | Wind | `NormalFeverAtkPower` 50; `FireFeverAtkPower` 50; `IceFeverAtkPower` 50; `WindFeverAtkPower` 50 |
| Fury Bracelet III | 3 | Wind | `NormalFeverAtkPower` 70; `FireFeverAtkPower` 70; `IceFeverAtkPower` 70; `WindFeverAtkPower` 70 |
| Fury Bracelet + | 3 | Wind | `NormalFeverAtkPower` 30 per WindElementNum; `FireFeverAtkPower` 30 per WindElementNum; `IceFeverAtkPower` 30 per WindElementNum; `WindFeverAtkPower` 30 per WindElementNum |
| Inferno Ring I | 1 | Fire | `FireDamage` 10 |
| Inferno Ring II | 2 | Fire | `FireDamage` 20 |
| Inferno Ring III | 3 | Fire | `FireDamage` 30 |
| Inferno Ring + | 3 | Fire | `FireDamage` 10 per FireElementNum |
| Tenacity Ring | 3 | Fire | `FireDamage` 50 [on Hit, HpRateSelfLess 30] |
| Melee Ring | 3 | Fire | `FireDamage` 50 [on Hit, DistanceLess 1.5] |
| Blizzard Ring I | 1 | Ice | `IceDamage` 10 |
| Blizzard Ring II | 2 | Ice | `IceDamage` 20 |
| Blizzard Ring III | 3 | Ice | `IceDamage` 30 |
| Blizzard Ring + | 3 | Ice | `IceDamage` 10 per IceElementNum |
| Deadly Ring | 3 | Ice | `IceDamage` 50 [on CriticalHit] |
| Hawkeye Ring | 3 | Ice | `IceDamage` 50 [on Hit, DistanceMore 2] |
| Tempest Ring I | 1 | Wind | `WindDamage` 10 |
| Tempest Ring II | 2 | Wind | `WindDamage` 20 |
| Tempest Ring III | 3 | Wind | `WindDamage` 30 |
| Tempest Ring + | 3 | Wind | `WindDamage` 10 per WindElementNum |
| Float Ring | 3 | Wind | `WindDamage` 50 [on Hit, AirSelf 0] |
| Chain Ring | 3 | Wind | `WindDamage` 3 per HitNum [on Hit, Combo 1] |
| Igniguard Ring I | 1 | Fire | `ResistFire` 5 |
| Igniguard Ring II | 2 | Fire | `ResistFire` 7 |
| Igniguard Ring III | 3 | Fire | `ResistFire` 10 |
| Glaciguard Ring I | 1 | Ice | `ResistIce` 5 |
| Glaciguard Ring II | 2 | Ice | `ResistIce` 7 |
| Glaciguard Ring III | 3 | Ice | `ResistIce` 10 |
| Aeroguard Ring I | 1 | Wind | `ResistWind` 5 |
| Aeroguard Ring II | 2 | Wind | `ResistWind` 7 |
| Aeroguard Ring III | 3 | Wind | `ResistWind` 10 |
| Scalding Earring I | 1 | Fire | `StatusEffectRateFire` 60 |
| Scalding Earring II | 2 | Fire | `StatusEffectRateFire` 80 |
| Scalding Earring III | 3 | Fire | `StatusEffectRateFire` 100 |
| Frostbite Earring I | 1 | Ice | `StatusEffectRateIce` 60 |
| Frostbite Earring II | 2 | Ice | `StatusEffectRateIce` 80 |
| Frostbite Earring III | 3 | Ice | `StatusEffectRateIce` 100 |
| Windscar Earring I | 1 | Wind | `StatusEffectRateWind` 60 |
| Windscar Earring II | 2 | Wind | `StatusEffectRateWind` 80 |
| Windscar Earring III | 3 | Wind | `StatusEffectRateWind` 100 |
| Scaldguard Earring I | 1 | Fire | `ResistBurn` 20 |
| Scaldguard Earring II | 2 | Fire | `ResistBurn` 30 |
| Scaldguard Earring III | 3 | Fire | `ResistBurn` 50 |
| Frostguard Earring I | 1 | Ice | `ResistFreeze` 20 |
| Frostguard Earring II | 2 | Ice | `ResistFreeze` 30 |
| Frostguard Earring III | 3 | Ice | `ResistFreeze` 50 |
| Windguard Earring I | 1 | Wind | `ResistSlow` 20 |
| Windguard Earring II | 2 | Wind | `ResistSlow` 30 |
| Windguard Earring III | 3 | Wind | `ResistSlow` 50 |
| Pyroblast Charm I | 1 | Fire | `FireBullet01` 1 (Fire only) [on OnAttack] |
| Pyroblast Charm II | 2 | Fire | `FireBullet01` 2 (Fire only) [on OnAttack] |
| Pyroblast Charm III | 3 | Fire | `FireBullet01` 3 (Fire only) [on OnAttack] |
| Cryoblast Charm I | 1 | Ice | `IceBullet01` 1 (Ice only) [on OnAttack] |
| Cryoblast Charm II | 2 | Ice | `IceBullet01` 2 (Ice only) [on OnAttack] |
| Cryoblast Charm III | 3 | Ice | `IceBullet01` 3 (Ice only) [on OnAttack] |
| Aeroblast Charm I | 1 | Wind | `WindBullet01` 1 (Wind only) [on OnAttack] |
| Aeroblast Charm II | 2 | Wind | `WindBullet01` 2 (Wind only) [on OnAttack] |
| Aeroblast Charm III | 3 | Wind | `WindBullet01` 3 (Wind only) [on OnAttack] |
| Combustion Amulet I | 1 | Fire | `Explode01` 1 [on OnStriking, DistanceLess 1.5] |
| Combustion Amulet II | 2 | Fire | `Explode01` 2 [on OnStriking, DistanceLess 1.5] |
| Combustion Amulet III | 3 | Fire | `Explode01` 3 [on OnStriking, DistanceLess 1.5] |
| Icicle Amulet I | 1 | Ice | `Icicle01` 1 [on OnStriking, DistanceMore 2] |
| Icicle Amulet II | 2 | Ice | `Icicle01` 2 [on OnStriking, DistanceMore 2] |
| Icicle Amulet III | 3 | Ice | `Icicle01` 3 [on OnStriking, DistanceMore 2] |
| Thunderbolt Amulet I | 1 | Wind | `Lightning01` 1 [on OnStriking, AirSelf 0] |
| Thunderbolt Amulet II | 2 | Wind | `Lightning01` 2 [on OnStriking, AirSelf 0] |
| Thunderbolt Amulet III | 3 | Wind | `Lightning01` 3 [on OnStriking, AirSelf 0] |
| Blazing Talisman I | 1 | Fire | `BurningDash01` 1 |
| Blazing Talisman II | 2 | Fire | `BurningDash01` 2 |
| Blazing Talisman III | 3 | Fire | `BurningDash01` 3 |
| Glacial Talisman I | 1 | Ice | `IcyRoad01` 1 |
| Glacial Talisman II | 2 | Ice | `IcyRoad01` 2 |
| Glacial Talisman III | 3 | Ice | `IcyRoad01` 3 |
| Charged Talisman I | 1 | Wind | `LightingBall01` 1 |
| Charged Talisman II | 2 | Wind | `LightingBall01` 2 |
| Charged Talisman III | 3 | Wind | `LightingBall01` 3 |
| Hunter's Moonstone | 1 | Normal | `PassiveAtkPower` 10; `HpRate` 5 |
| Hunter's Opal | 1 | Normal | `PassiveAtkPower` 10; `DealtDamage` 3 |
| Hunter's Diamond | 1 | Normal | `PassiveAtkPower` 10; `TakenDamage` -1 |
| Hunter's Ruby | 1 | Fire | `PassiveAtkPower` 10; `FireDamage` 5 |
| Hunter's Sapphire | 1 | Ice | `PassiveAtkPower` 10; `IceDamage` 5 |
| Hunter's Emerald | 1 | Wind | `PassiveAtkPower` 10; `WindDamage` 5 |
| Hunter's Garnet | 1 | Fire | `PassiveAtkPower` 10; `ResistFire` 3 |
| Hunter's Aquamarine | 1 | Ice | `PassiveAtkPower` 10; `ResistIce` 3 |
| Hunter's Peridot | 1 | Wind | `PassiveAtkPower` 10; `ResistWind` 3 |
| Hunter's Amethyst | 1 | Normal | `PassiveAtkPower` 10; `CoolDown` 3 |
| Hunter's Topaz | 1 | Normal | `PassiveAtkPower` 10; `GoldUp` 5 |
| Hunter's Lapis Lazuli | 1 | Normal | `PassiveAtkPower` 10; `ManaUp` 5 |
| Serenity Bandage | 2 | Normal | `ClearHeal` 10 |
| Remedy Bandage | 1 | Normal | `DefeatRecover` 10 |
| Panacea Bandage | 1 | Normal | `PotionRecover` |
| Resurrection Doll | 3 | Normal | `Continue` 1 |
| Resilient Corsage | 3 | Normal | `Guts` 50 |
| Vajra Corsage | 3 | Normal | `DamageOne` 10 |
| Vigilant Corsage | 2 | Normal | `RegistGimicDamage` 50 |
| Dimensional Hourglass | 3 | Normal | `CoolDown` 30 |
| Wicked Stitches | 3 | Normal | `NormalCritical` 100 [on BackAttack]; `FireCritical` 100 [on BackAttack]; `IceCritical` 100 [on BackAttack]; `WindCritical` 100 [on BackAttack] |
| Resolute Lantern | 3 | Normal | `ClearFeaver` 5 |
| Scorched Clip | 2 | Fire | `StatusEffectFireDamge` 100 |
| Frozen Clip | 2 | Ice | `StatusEffectTimeIce` 30 |
| Cursed Clip | 2 | Wind | `StatusEffectWindDeBuf` 50 |
| Burning Barrette | 2 | Fire | `StatusEffectRankFire` 1 |
| Freezing Barrette | 2 | Ice | `StatusEffectRankIce` 1 |
| Breezy Barrette | 2 | Wind | `StatusEffectRankWind` 1 |
| Sleepy Tiara | 3 | Normal | `EnterStunRate` 10 |
| Springy Anklet | 3 | Normal | `Jump` 1 |
| Swiftest Boots | 3 | Normal | `MoveSpeed` 30 |
| Dashing Scarf | 3 | Normal | `NoHitDash` |
| Fortune's Coin | 1 | Normal | `GoldUp` 10 |
| Scavenger's Coin | 2 | Normal | `AddItemTresureNoDamge` 100 |
| Mystical Goblet | 1 | Normal | `ManaUp` 10 |
| Plucky Herb Pot | 2 | Normal | `AddItemTresureHalfDamge` |
| All-Seeing Compass | 3 | Normal | `OpenMap` |
| Conflagrant Regalia | 3 | Fire | `DeadExplode01` [on OnDead] |
| Crystalline Regalia | 3 | Ice | `IceWall01` [on OnStriking, HpRateTrgMore 100] |
| Fulminous Regalia | 3 | Wind | `ChainLightning01` [on OnStriking, HpRateTrgBetween 50] |
| Master Merchant's Turban | 3 | Normal | `DiscountShopEvery` 3 |
| Trusty Piggy Bank | 3 | Normal | `KeepGold` |
| Meteorite Emblem | 3 | Fire | `AddComet01` if FireElementNum >= 5 (Fire only) [on OnStriking, ComboIdx 0] |
| Blizzard Emblem | 3 | Ice | `AddBlizzard01` if IceElementNum >= 5 (Ice only) [on OnStriking, ComboIdx 0] |
| Electroshock Emblem | 3 | Wind | `AddDischarge01` if WindElementNum >= 5 (Wind only) [on OnStriking, ComboIdx 0] |
| Treacherous Gloves | 3 | Normal | `ForceReaction` 1 [on BackAttack] |
| Swift Combat Boots | 3 | Normal | `TelepAfterDamage` 30 |

## Statues

53 statues, placed on pedestals in town.

| Statue | Effect |
|---|---|
| Bronze Huey Statue | `NormalAtkPower` 5; `FireAtkPower` 5; `IceAtkPower` 5; `WindAtkPower` 5 |
| Silver Huey Statue | `NormalAtkPower` 10; `FireAtkPower` 10; `IceAtkPower` 10; `WindAtkPower` 10 |
| Gold Huey Statue | `NormalAtkPower` 15; `FireAtkPower` 15; `IceAtkPower` 15; `WindAtkPower` 15 |
| Bronze Lionel Statue | `NormalUniqAtkPower` 5; `FireUniqAtkPower` 5; `IceUniqAtkPower` 5; `WindUniqAtkPower` 5 |
| Silver Lionel Statue | `NormalUniqAtkPower` 10; `FireUniqAtkPower` 10; `IceUniqAtkPower` 10; `WindUniqAtkPower` 10 |
| Gold Lionel Statue | `NormalUniqAtkPower` 15; `FireUniqAtkPower` 15; `IceUniqAtkPower` 15; `WindUniqAtkPower` 15 |
| Bronze Rascal Statue | `GoldUp` 5 |
| Silver Rascal Statue | `GoldUp` 10 |
| Gold Rascal Statue | `GoldUp` 15 |
| Bronze Victoria Statue | `ConvertManaUp` 5 |
| Silver Victoria Statue | `ConvertManaUp` 10 |
| Gold Victoria Statue | `ConvertManaUp` 15 |
| Bronze Drake Statue | `CoolDown` 5 |
| Silver Drake Statue | `CoolDown` 10 |
| Gold Drake Statue | `CoolDown` 15 |
| Bronze Felicity Statue | `Hp` 20 |
| Silver Felicity Statue | `Hp` 40 |
| Gold Felicity Statue | `Hp` 60 |
| Bronze Kunoichi Statue | `GetAccessaryHeal` 10 |
| Silver Kunoichi Statue | `GetAccessaryHeal` 20 |
| Gold Kunoichi Statue | `GetAccessaryHeal` 30 |
| Bronze Freya Statue | `NormalCriticalDamage` 10; `FireCriticalDamage` 10; `IceCriticalDamage` 10; `WindCriticalDamage` 10 |
| Silver Freya Statue | `NormalCriticalDamage` 20; `FireCriticalDamage` 20; `IceCriticalDamage` 20; `WindCriticalDamage` 20 |
| Gold Freya Statue | `NormalCriticalDamage` 30; `FireCriticalDamage` 30; `IceCriticalDamage` 30; `WindCriticalDamage` 30 |
| Bronze Chuck Statue | `DealtDamage` 10 [on Hit, Combo 15] |
| Silver Chuck Statue | `DealtDamage` 10 [on Hit, Combo 10] |
| Gold Chuck Statue | `DealtDamage` 10 [on Hit, Combo 5] |
| Bronze Makeway Statue | `TakenDamage` -3 |
| Silver Makeway Statue | `TakenDamage` -5 |
| Gold Makeway Statue | `TakenDamage` -7 |
| Bronze Sparrow Statue | `NormalFeverAtkPower` 15; `FireFeverAtkPower` 15; `IceFeverAtkPower` 15; `WindFeverAtkPower` 15 |
| Silver Sparrow Statue | `NormalFeverAtkPower` 30; `FireFeverAtkPower` 30; `IceFeverAtkPower` 30; `WindFeverAtkPower` 30 |
| Gold Sparrow Statue | `NormalFeverAtkPower` 45; `FireFeverAtkPower` 45; `IceFeverAtkPower` 45; `WindFeverAtkPower` 45 |
| Bronze Angela Statue | `AddRecoverPotion` 5 |
| Silver Angela Statue | `AddRecoverPotion` 10 |
| Gold Angela Statue | `AddRecoverPotion` 15 |
| Bronze Trey Statue | `DiscountShop` 5 |
| Silver Trey Statue | `DiscountShop` 10 |
| Gold Trey Statue | `DiscountShop` 15 |
| Bronze Claire Statue | `GetAllyHeal` 10 |
| Silver Claire Statue | `GetAllyHeal` 20 |
| Gold Claire Statue | `GetAllyHeal` 30 |
| Silver Treasure Chest Statue | `GetInitItem` 1 |
| Gold Treasure Chest Statue | `GetInitItem` 2 |
| Silver King Statue | `FireDamage` 10 |
| Gold King Statue | `FireDamage` 20 |
| Silver Queen Statue | `IceDamage` 10 |
| Gold Queen Statue | `IceDamage` 20 |
| Silver Jack Statue | `WindDamage` 10 |
| Gold Jack Statue | `WindDamage` 20 |
| Gold Zipper Statue | `TelepCoolDown` 90 |
| Gold Noah Little Statue | `EnemyHPRate` 500 |
| Gold Noah & Zipper Statue | `Continue` 1 |

## Crystals

Crystals stack; their bonus grows with how many of that element you carry.

| Crystal | Effect |
|---|---|
| Red Crystal | `DealtDamage` 10 [on Hit, DistanceLess 1.5]; `DealtDamage` 1-15:12 (by count); `HpRate` 1:30, 2:28, 3:26, 4:24, 5:22, 6:20, 7:18, 8:16, 9:14, 10-15:12 (by count) |
| Blue Crystal | `DealtDamage` 10 [on Hit, DistanceMore 2]; `DealtDamage` 1-15:18 (by count); `HpRate` 1:20, 2:19, 3:18, 4:16, 5:15, 6:14, 7:12, 8:11, 9:10, 10-15:8 (by count) |
| Green Crystal | `DealtDamage` 1 per HitNum [on Hit, Combo 1]; `DealtDamage` 1-15:15 (by count); `HpRate` 1:25, 2:23, 3:22, 4:20, 5:19, 6:17, 7:16, 8:14, 9:13, 10-15:11 (by count) |

## Lilliputs: skills and abilities

Each Lilliput gives Noah an attack and a skill (cd = cooldown in seconds). The S forms are the evolved versions and add a passive ability.

| Lilliput | Element | Rarity | Attack and skills | Ability (passive) |
|---|---|---:|---|---|
| Ratty | Normal | 1 | Slice, Dice (5s cd) | - |
| Ratty S | Normal | 1 | Slice, Dice (5s cd) | `HpRate` 10 |
| Huey | Normal | 1 | Rend, Rolling Blade (6s cd) | - |
| Huey S | Normal | 1 | Rend, Rolling Blade (6s cd) | `DealtDamage` 5 |
| Sling | Normal | 1 | Slingshot, Plunger Shot (6s cd) | - |
| Sling S | Normal | 1 | Slingshot, Plunger Shot (6s cd) | `HpRate` 10 |
| Spike | Fire | 1 | Bop 'Em, Clobber (10s cd) | - |
| Spike S | Fire | 1 | Bop 'Em, Clobber (10s cd) | `NormalAtkPower` 30; `FireAtkPower` 30; `IceAtkPower` 30; `WindAtkPower` 30 |
| Peck | Wind | 1 | Lance, Impale (6s cd) | - |
| Peck S | Wind | 1 | Lance, Impale (6s cd) | `NormalFever` 30; `FireFever` 30; `IceFever` 30; `WindFever` 30 |
| Doomflap | Fire | 1 | Fireball, Spit Flame (7s cd) | - |
| Doomflap S | Fire | 1 | Fireball, Spit Flame (7s cd) | `FireDamage` 10 |
| Maverick | Fire | 1 | Launcher, Homing Blast (7s cd) | - |
| Maverick S | Fire | 1 | Launcher, Homing Blast (7s cd) | `CoolDown` 10 |
| Triptrap | Ice | 1 | Icicle, Freeze (8s cd) | - |
| Triptrap S | Ice | 1 | Icicle, Freeze (8s cd) | `NormalCritical` 20; `FireCritical` 20; `IceCritical` 20; `WindCritical` 20 |
| Drake | Fire | 1 | Slash, Shield Tackle (12s cd) | - |
| Drake S | Fire | 1 | Slash, Shield Tackle (12s cd) | `NormalUniqAtkPower` 30; `FireUniqAtkPower` 30; `IceUniqAtkPower` 30; `WindUniqAtkPower` 30 |
| Sparrow | Normal | 1 | Spread Shot, Rain of Arrows (5s cd) | - |
| Sparrow S | Normal | 1 | Spread Shot, Rain of Arrows (5s cd) | `MoveSpeed` 10 |
| Penguin Knight | Ice | 1 | Fishy Slap, On the Rocks (5s cd) | - |
| Penguin Knight S | Ice | 1 | Fishy Slap, On the Rocks (5s cd) | `NormalCriticalDamage` 30; `FireCriticalDamage` 30; `IceCriticalDamage` 30; `WindCriticalDamage` 30 |
| Trey | Ice | 1 | Yoink!, Oh No You Don't! (10s cd) | - |
| Trey S | Ice | 1 | Yoink!, Oh No You Don't! (10s cd) | `GoldUp` 10 |
| Makeway | Normal | 2 | Smash, Roadblock (9s cd) | - |
| Makeway S | Normal | 2 | Smash, Roadblock (9s cd) | `TakenDamage` -3 |
| Thump | Normal | 1 | Whack, Tantrum (8s cd) | - |
| Thump S | Normal | 1 | Whack, Tantrum (8s cd) | `DealtDamage` 5 |
| Buzz | Fire | 2 | Firebomb, Air Raid (13s cd) | - |
| Buzz S | Fire | 2 | Firebomb, Air Raid (13s cd) | `CoolDown` 10 |
| Claire | Wind | 1 | Aero, Drain (14s cd) | - |
| Claire S | Wind | 1 | Aero, Drain (14s cd) | `DrainRateUp` 10; `DrainMaxRateUp` 3 |
| Lionel | Fire | 2 | Blaze, Lionheart (14s cd) | - |
| Lionel S | Fire | 2 | Blaze, Lionheart (14s cd) | `DeathAtkRateUp` 20 |
| Kunoichi | Ice | 2 | Flash Blade, Assassinate (12s cd) | - |
| Kunoichi S | Ice | 2 | Flash Blade, Assassinate (12s cd) | `SkillStun` 100 |
| Sophie | Ice | 2 | Sphere, Absolute Zero (11s cd) | - |
| Sophie S | Ice | 2 | Sphere, Absolute Zero (11s cd) | `IceDamage` 10 |
| Victoria | Normal | 2 | Photon, Overflow (10s cd) | - |
| Victoria S | Normal | 2 | Photon, Overflow (10s cd) | `ManaUp` 10 |
| Angela | Wind | 2 | Gust of Wind, Blessed Breeze (14s cd) | - |
| Angela S | Wind | 2 | Gust of Wind, Blessed Breeze (14s cd) | `AddRecoverPotion` 10 |
| Freya | Ice | 3 | Cleave, Ice Brand (12s cd) | - |
| Freya S | Ice | 3 | Cleave, Ice Brand (12s cd) | `NormalCriticalDamage` 30; `FireCriticalDamage` 30; `IceCriticalDamage` 30; `WindCriticalDamage` 30 |
| Buttons | Wind | 1 | Clobber, Kaboom! (7s cd) | - |
| Buttons S | Wind | 1 | Clobber, Kaboom! (7s cd) | `NormalFeverAtkPower` 30; `FireFeverAtkPower` 30; `IceFeverAtkPower` 30; `WindFeverAtkPower` 30 |
| Chuck | Wind | 2 | Uppercut, Finishing Strike (8s cd) | - |
| Chuck S | Wind | 2 | Uppercut, Finishing Strike (8s cd) | `WindDamage` 10 |
| Firehouse | Normal | 2 | Cannonball, Party Cannon (6s cd) | - |
| Firehouse S | Normal | 2 | Cannonball, Party Cannon (6s cd) | `TakenDamage` -3 |
| Pierce | Wind | 3 | Rising Lance, Javelin Strike (12s cd) | - |
| Pierce S | Wind | 3 | Rising Lance, Javelin Strike (12s cd) | `WindDamage` 10 |
| Heidi | Wind | 2 | Fall, Twister (10s cd) | - |
| Heidi S | Wind | 2 | Fall, Twister (10s cd) | `NormalFever` 30; `FireFever` 30; `IceFever` 30; `WindFever` 30 |
| Waterwheel | Ice | 2 | Make it Hail, Icy Burn (7s cd) | - |
| Waterwheel S | Ice | 2 | Make it Hail, Icy Burn (7s cd) | `IceDamage` 10 |
| Felicity | Fire | 2 | Slam, Windup Smash (14s cd) | - |
| Felicity S | Fire | 2 | Slam, Windup Smash (14s cd) | `DeathAtkRateUp` 20 |
| Cog | Normal | 1 | Snare, Drill (5s cd) | - |
| Cog S | Normal | 1 | Snare, Drill (5s cd) | `HpRate` 10 |
| Bramwell | Wind | 3 | Mirage, Blood Edge (19s cd) | - |
| Bramwell S | Wind | 3 | Mirage, Blood Edge (19s cd) | `DrainRateUp` 10; `DrainMaxRateUp` 3 |
| Flame Dragon | Fire | 2 | Flame Slam, Flame Breath (12s cd) | - |
| Flame Dragon S | Fire | 2 | Flame Slam, Flame Breath (12s cd) | `NormalAtkPower` 30; `FireAtkPower` 30; `IceAtkPower` 30; `WindAtkPower` 30 |
| Frost Dragon | Ice | 2 | Freeze Slam, Freeze Breath (8s cd) | - |
| Frost Dragon S | Ice | 2 | Freeze Slam, Freeze Breath (8s cd) | `NormalCriticalDamage` 30; `FireCriticalDamage` 30; `IceCriticalDamage` 30; `WindCriticalDamage` 30 |
| Storm Dragon | Wind | 2 | Hurricane Slam, Hurricane Breath (10s cd) | - |
| Storm Dragon S | Wind | 2 | Hurricane Slam, Hurricane Breath (10s cd) | `NormalFeverAtkPower` 30; `FireFeverAtkPower` 30; `IceFeverAtkPower` 30; `WindFeverAtkPower` 30 |
| Tristan | Fire | 3 | Ignite, Wrath (15s cd) | - |
| Tristan S | Fire | 3 | Ignite, Wrath (15s cd) | `FireDamage` 10 |
| Tomoe | Fire | 3 | Twinblade, Dance of Swords (15s cd) | - |
| Tomoe S | Fire | 3 | Twinblade, Dance of Swords (15s cd) | `NormalUniqAtkPower` 30; `FireUniqAtkPower` 30; `IceUniqAtkPower` 30; `WindUniqAtkPower` 30 |
| Reaper | Ice | 3 | Scythe, Death (16s cd) | - |
| Reaper S | Ice | 3 | Scythe, Death (16s cd) | `SkillStun` 100 |
| King | Fire | 3 | Fiery Crush, Hammerfall (18s cd) | - |
| King S | Fire | 3 | Fiery Crush, Hammerfall (18s cd) | `NormalAtkPower` 30; `FireAtkPower` 30; `IceAtkPower` 30; `WindAtkPower` 30 |
| Queen | Ice | 3 | Blades of Frost, Realm of Ice (16s cd) | - |
| Queen S | Ice | 3 | Blades of Frost, Realm of Ice (16s cd) | `NormalCritical` 20; `FireCritical` 20; `IceCritical` 20; `WindCritical` 20 |
| Jack | Wind | 3 | Blade Barrage, Judgment (12s cd) | - |
| Jack S | Wind | 3 | Blade Barrage, Judgment (12s cd) | `MoveSpeed` 10 |
| Ace | Normal | 3 | Blade Shock, Worldrender (16s cd) | - |
| Ace S | Normal | 3 | Blade Shock, Worldrender (16s cd) | `DealtDamage` 5 |
| Halvor | Fire | 3 | Crush, Shockwave (16s cd) | - |
| Halvor S | Fire | 3 | Crush, Shockwave (16s cd) | `NormalAtkPower` 30; `FireAtkPower` 30; `IceAtkPower` 30; `WindAtkPower` 30 |
| Pirate King Kidd | Ice | 3 | Anchors Aweigh, Swing (13s cd) | - |
| Pirate King Kidd S | Ice | 3 | Anchors Aweigh, Swing (13s cd) | `GoldUp` 10 |
| Goddess Amelie | Wind | 3 | Aeolian Melody, Divine Wind (11s cd) | - |
| Goddess Amelie S | Wind | 3 | Aeolian Melody, Divine Wind (11s cd) | `AddRecoverPotion` 10 |
| Quickshot | Fire | 3 | Point-Blank Shot, Ground Gunning (15s cd) | - |
| Quickshot S | Fire | 3 | Point-Blank Shot, Ground Gunning (15s cd) | `CoolDown` 10 |
| Oceane | Ice | 3 | Biting Chill, Diamond Dust (14s cd) | - |
| Oceane S | Ice | 3 | Biting Chill, Diamond Dust (14s cd) | `IceDamage` 10 |
| Hanzo | Wind | 3 | Mortality, Counterstrike (14s cd) | - |
| Hanzo S | Wind | 3 | Mortality, Counterstrike (14s cd) | `WindDamage` 10 |

## Affection bonuses

Raising a Lilliput's affection (Dearness) unlocks a passive at each level.

| Lilliput | Lv1 | Lv2 | Lv3 | Lv4 | Lv5 |
|---|---|---|---|---|---|
| Ace | `CoolDown` 3 | `CoolDown` 3 | `CoolDown` 3 | `CoolDown` 3 | `CoolDown` 3 |
| Angela | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 |
| Bramwell | `CoolDown` 3 | `WindFever` 5 | `CoolDown` 3 | `WindUniqAtkPower` 3 | `CoolDown` 3 |
| Buttons | `WindUniqAtkPower` 3 | `WindFever` 5 | `WindUniqAtkPower` 3 | `CoolDown` 3 | `WindUniqAtkPower` 3 |
| Buzz | `CoolDown` 3 | `FireFever` 5 | `CoolDown` 3 | `FireUniqAtkPower` 3 | `CoolDown` 3 |
| Chuck | `WindFever` 5 | `WindUniqAtkPower` 3 | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 |
| Claire | `CoolDown` 3 | `WindFever` 5 | `CoolDown` 3 | `WindAtkPower` 2 | `CoolDown` 3 |
| Cog | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 | `NormalFever` 5 | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 |
| Doomflap | `FireUniqAtkPower` 3 | `FireFever` 5 | `FireUniqAtkPower` 3 | `CoolDown` 3 | `FireUniqAtkPower` 3 |
| Drake | `FireUniqAtkPower` 3 | `FireFever` 5 | `FireUniqAtkPower` 3 | `CoolDown` 3 | `FireUniqAtkPower` 3 |
| Felicity | `FireUniqAtkPower` 3 | `FireFever` 5 | `FireUniqAtkPower` 3 | `CoolDown` 3 | `FireUniqAtkPower` 3 |
| Firehouse | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 | `NormalFever` 5 | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 |
| Flame Dragon | `FireAtkPower` 2 | `CoolDown` 3 | `FireAtkPower` 2 | `FireFever` 5 | `FireAtkPower` 2 |
| Freya | `IceCriticalDamage` 3 | `IceCritical` 3 | `IceCriticalDamage` 3 | `CoolDown` 3 | `IceCriticalDamage` 3 |
| Frost Dragon | `IceCriticalDamage` 3 | `IceCritical` 3 | `IceCriticalDamage` 3 | `IceAtkPower` 2 | `IceCriticalDamage` 3 |
| Goddess Amelie | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 |
| Halvor | `FireAtkPower` 2 | `FireUniqAtkPower` 3 | `FireAtkPower` 2 | `FireUniqAtkPower` 3 | `FireAtkPower` 2 |
| Hanzo | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 |
| Heidi | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 |
| Huey | `NormalUniqAtkPower` 3 | `NormalCritical` 3 | `NormalUniqAtkPower` 3 | `NormalCritical` 3 | `NormalUniqAtkPower` 3 |
| Jack | `WindFever` 5 | `WindFever` 5 | `WindFever` 5 | `WindFever` 5 | `WindFever` 5 |
| King | `FireAtkPower` 2 | `FireAtkPower` 2 | `FireAtkPower` 2 | `FireAtkPower` 2 | `FireAtkPower` 2 |
| Kunoichi | `CoolDown` 3 | `IceCritical` 3 | `CoolDown` 3 | `IceCriticalDamage` 3 | `CoolDown` 3 |
| Lionel | `CoolDown` 3 | `FireFever` 5 | `CoolDown` 3 | `FireUniqAtkPower` 3 | `CoolDown` 3 |
| Makeway | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 | `NormalFever` 5 | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 |
| Maverick | `CoolDown` 3 | `FireAtkPower` 2 | `CoolDown` 3 | `FireUniqAtkPower` 3 | `CoolDown` 3 |
| Oceane | `IceCriticalDamage` 3 | `IceAtkPower` 2 | `IceCriticalDamage` 3 | `IceAtkPower` 2 | `IceCriticalDamage` 3 |
| Peck | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 | `WindUniqAtkPower` 3 | `WindFever` 5 |
| Penguin Knight | `IceCriticalDamage` 3 | `IceAtkPower` 2 | `IceCriticalDamage` 3 | `IceCritical` 3 | `IceCriticalDamage` 3 |
| Pierce | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 |
| Pirate King Kidd | `IceCriticalDamage` 3 | `IceCritical` 3 | `IceCriticalDamage` 3 | `IceCritical` 3 | `IceCriticalDamage` 3 |
| Queen | `IceCritical` 3 | `IceCritical` 3 | `IceCritical` 3 | `IceCritical` 3 | `IceCritical` 3 |
| Quickshot | `CoolDown` 3 | `FireUniqAtkPower` 3 | `CoolDown` 3 | `FireUniqAtkPower` 3 | `CoolDown` 3 |
| Ratty | `NormalAtkPower` 2 | `NormalCritical` 3 | `NormalAtkPower` 2 | `NormalCritical` 3 | `NormalAtkPower` 2 |
| Reaper | `CoolDown` 3 | `IceFever` 5 | `CoolDown` 3 | `IceUniqAtkPower` 3 | `CoolDown` 3 |
| Sling | `NormalUniqAtkPower` 3 | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 | `NormalFever` 5 | `NormalUniqAtkPower` 3 |
| Sophie | `IceCritical` 3 | `IceCriticalDamage` 3 | `IceFever` 5 | `IceCritical` 3 | `IceCriticalDamage` 3 |
| Sparrow | `NormalUniqAtkPower` 3 | `NormalCritical` 3 | `NormalUniqAtkPower` 3 | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 |
| Spike | `FireAtkPower` 2 | `FireAtkPower` 2 | `FireFever` 5 | `FireAtkPower` 2 | `FireAtkPower` 2 |
| Storm Dragon | `WindFever` 5 | `WindAtkPower` 2 | `WindFever` 5 | `CoolDown` 3 | `WindFever` 5 |
| Thump | `NormalAtkPower` 2 | `NormalCritical` 3 | `NormalAtkPower` 2 | `NormalCritical` 3 | `NormalAtkPower` 2 |
| Tomoe | `FireUniqAtkPower` 3 | `CoolDown` 3 | `FireUniqAtkPower` 3 | `FireAtkPower` 2 | `FireUniqAtkPower` 3 |
| Trey | `IceCritical` 3 | `IceAtkPower` 2 | `IceCritical` 3 | `CoolDown` 3 | `IceCritical` 3 |
| Triptrap | `IceCritical` 3 | `IceFever` 5 | `IceCritical` 3 | `IceCriticalDamage` 3 | `IceCritical` 3 |
| Tristan | `FireUniqAtkPower` 3 | `FireAtkPower` 2 | `FireUniqAtkPower` 3 | `FireFever` 5 | `FireUniqAtkPower` 3 |
| Victoria | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 | `CoolDown` 3 | `NormalAtkPower` 2 | `NormalUniqAtkPower` 3 |
| Waterwheel | `IceCritical` 3 | `CoolDown` 3 | `IceCritical` 3 | `IceCriticalDamage` 3 | `IceCritical` 3 |

## Skins

| Skin | Element | Passive |
|---|---|---|
| Alchemist Noah | Normal | - |
| Flameaxe Noah | Fire | `ResistFire` 5 |
| Frostblade Noah | Ice | `ResistIce` 5 |
| Windspear Noah | Wind | `ResistWind` 5 |
| Fireblessed Oracle Noah | Fire | `TakenDamage` -3 |
| Blazing Chef Noah | Fire | `AddRecoverPotion` 5 |
| Silversea Corsair Noah | Ice | `GoldUp` 5 |
| Frostgrace Dancer Noah | Ice | `NormalCriticalDamage` 5; `FireCriticalDamage` 5; `IceCriticalDamage` 5; `WindCriticalDamage` 5 |
| Tempest Sage Noah | Wind | `NormalFeverAtkPower` 10; `FireFeverAtkPower` 10; `IceFeverAtkPower` 10; `WindFeverAtkPower` 10 |
| Stormwroth Maid Noah | Wind | `ConvertManaUp` 5 |
| White Mage Noah | Wind | `Jump` 1 |
| Gourmet Guild Princess Noah | Fire | `HpRate` 10 |
| Sub Zero Knight Noah | Ice | `CoolDown` 5 |
| Ruler of the Racetrack Noah | Normal | `MoveSpeed` 10 |
| Zipper | Normal | `Jump` 1; `MoveSpeed` 10; `NoHitDashWithTime` 0.125; `Hp` -25; `TelepCoolDown` 95 |

## Economy and loot

Everything in the game data about gold, mana, shops and drops. Table and pool IDs are kept so the sections can point at each other. Reading the IDs:

- `01`, `02`, `03` are the three areas (stages). `n`, `r`, `sr` are the rarity tiers: normal, rare, super rare.
- `hl` or `hell` is Hell mode, `br` is Boss Rush, `bos` a boss, `mbos` a mid-boss, `alc` an alchemy cauldron, `cry` a crystal room.
- Percentages are each entry's share of its table's weights, so they add up to 100% per roll. Entries marked (Hell mode) or (not Hell mode) only apply in that mode; that reading comes from the `hl` names.
- Dev test tables (`test_...`) are left out.

### Gold and mana values

The price columns are the `Value` (items) and `Gold` (Lilliputs) fields; shops most likely charge this. "Mana" is what you get for converting it into mana.

#### Consumables and materials

| Item | Price | Effect when picked up | Affection given |
|---|---:|---|---:|
| Ruins Key | 300 | - | - |
| Herb | 100 | Heals 40 | - |
| Superior Herb | 300 | Heals 100 | - |
| Excellent Herb | 800 | Heals 200 | - |
| Avatar Energy | 1000 | Fills energy 10000 | - |
| Gate Element | 1000 | Adds a gate item 1 | - |
| Tiny Gift | 0 | - | 100 |
| Gift | 0 | - | 200 |
| Nice Gift | 0 | - | 500 |
| Excellent Gift | 0 | - | 1000 |
| Perfect Gift | 0 | - | 3000 |

#### Accessories

| Accessory | Rarity | Price | Mana |
|---|---:|---:|---:|
| Life Brooch I | 1 | 500 | 30 |
| Life Brooch II | 2 | 1000 | 60 |
| Life Brooch III | 3 | 1500 | 90 |
| Vigor Brooch I | 1 | 500 | 30 |
| Vigor Brooch II | 2 | 1000 | 60 |
| Vigor Brooch III | 3 | 1500 | 90 |
| Durable Brooch I | 1 | 500 | 30 |
| Durable Brooch II | 2 | 1000 | 60 |
| Durable Brooch III | 3 | 1500 | 90 |
| Mighty Bracelet I | 1 | 500 | 30 |
| Mighty Bracelet II | 2 | 1000 | 60 |
| Mighty Bracelet III | 3 | 1500 | 90 |
| Mighty Bracelet + | 3 | 1500 | 90 |
| Fierce Bracelet I | 1 | 500 | 30 |
| Fierce Bracelet II | 2 | 1000 | 60 |
| Fierce Bracelet III | 3 | 1500 | 90 |
| Fierce Bracelet + | 3 | 1500 | 90 |
| Critical Bracelet I | 1 | 500 | 30 |
| Critical Bracelet II | 2 | 1000 | 60 |
| Critical Bracelet III | 3 | 1500 | 90 |
| Critical Bracelet + | 3 | 1500 | 90 |
| Dire Bracelet I | 1 | 500 | 30 |
| Dire Bracelet II | 2 | 1000 | 60 |
| Dire Bracelet III | 3 | 1500 | 90 |
| Dire Bracelet + | 3 | 1500 | 90 |
| Zeal Bracelet I | 1 | 500 | 30 |
| Zeal Bracelet II | 2 | 1000 | 60 |
| Zeal Bracelet III | 3 | 1500 | 90 |
| Zeal Bracelet + | 3 | 1500 | 90 |
| Fury Bracelet I | 1 | 500 | 30 |
| Fury Bracelet II | 2 | 1000 | 60 |
| Fury Bracelet III | 3 | 1500 | 90 |
| Fury Bracelet + | 3 | 1500 | 90 |
| Inferno Ring I | 1 | 500 | 30 |
| Inferno Ring II | 2 | 1000 | 60 |
| Inferno Ring III | 3 | 1500 | 90 |
| Inferno Ring + | 3 | 1500 | 90 |
| Tenacity Ring | 3 | 1500 | 90 |
| Melee Ring | 3 | 1500 | 90 |
| Blizzard Ring I | 1 | 500 | 30 |
| Blizzard Ring II | 2 | 1000 | 60 |
| Blizzard Ring III | 3 | 1500 | 90 |
| Blizzard Ring + | 3 | 1500 | 90 |
| Deadly Ring | 3 | 1500 | 90 |
| Hawkeye Ring | 3 | 1500 | 90 |
| Tempest Ring I | 1 | 500 | 30 |
| Tempest Ring II | 2 | 1000 | 60 |
| Tempest Ring III | 3 | 1500 | 90 |
| Tempest Ring + | 3 | 1500 | 90 |
| Float Ring | 3 | 1500 | 90 |
| Chain Ring | 3 | 1500 | 90 |
| Igniguard Ring I | 1 | 500 | 30 |
| Igniguard Ring II | 2 | 1000 | 60 |
| Igniguard Ring III | 3 | 1500 | 90 |
| Glaciguard Ring I | 1 | 500 | 30 |
| Glaciguard Ring II | 2 | 1000 | 60 |
| Glaciguard Ring III | 3 | 1500 | 90 |
| Aeroguard Ring I | 1 | 500 | 30 |
| Aeroguard Ring II | 2 | 1000 | 60 |
| Aeroguard Ring III | 3 | 1500 | 90 |
| Scalding Earring I | 1 | 500 | 30 |
| Scalding Earring II | 2 | 1000 | 60 |
| Scalding Earring III | 3 | 1500 | 90 |
| Frostbite Earring I | 1 | 500 | 30 |
| Frostbite Earring II | 2 | 1000 | 60 |
| Frostbite Earring III | 3 | 1500 | 90 |
| Windscar Earring I | 1 | 500 | 30 |
| Windscar Earring II | 2 | 1000 | 60 |
| Windscar Earring III | 3 | 1500 | 90 |
| Scaldguard Earring I | 1 | 500 | 30 |
| Scaldguard Earring II | 2 | 1000 | 60 |
| Scaldguard Earring III | 3 | 1500 | 90 |
| Frostguard Earring I | 1 | 500 | 30 |
| Frostguard Earring II | 2 | 1000 | 60 |
| Frostguard Earring III | 3 | 1500 | 90 |
| Windguard Earring I | 1 | 500 | 30 |
| Windguard Earring II | 2 | 1000 | 60 |
| Windguard Earring III | 3 | 1500 | 90 |
| Pyroblast Charm I | 1 | 500 | 30 |
| Pyroblast Charm II | 2 | 1000 | 60 |
| Pyroblast Charm III | 3 | 1500 | 90 |
| Cryoblast Charm I | 1 | 500 | 30 |
| Cryoblast Charm II | 2 | 1000 | 60 |
| Cryoblast Charm III | 3 | 1500 | 90 |
| Aeroblast Charm I | 1 | 500 | 30 |
| Aeroblast Charm II | 2 | 1000 | 60 |
| Aeroblast Charm III | 3 | 1500 | 90 |
| Combustion Amulet I | 1 | 500 | 30 |
| Combustion Amulet II | 2 | 1000 | 60 |
| Combustion Amulet III | 3 | 1500 | 90 |
| Icicle Amulet I | 1 | 500 | 30 |
| Icicle Amulet II | 2 | 1000 | 60 |
| Icicle Amulet III | 3 | 1500 | 90 |
| Thunderbolt Amulet I | 1 | 500 | 30 |
| Thunderbolt Amulet II | 2 | 1000 | 60 |
| Thunderbolt Amulet III | 3 | 1500 | 90 |
| Blazing Talisman I | 1 | 500 | 30 |
| Blazing Talisman II | 2 | 1000 | 60 |
| Blazing Talisman III | 3 | 1500 | 90 |
| Glacial Talisman I | 1 | 500 | 30 |
| Glacial Talisman II | 2 | 1000 | 60 |
| Glacial Talisman III | 3 | 1500 | 90 |
| Charged Talisman I | 1 | 500 | 30 |
| Charged Talisman II | 2 | 1000 | 60 |
| Charged Talisman III | 3 | 1500 | 90 |
| Hunter's Moonstone | 1 | 500 | 30 |
| Hunter's Opal | 1 | 500 | 30 |
| Hunter's Diamond | 1 | 500 | 30 |
| Hunter's Ruby | 1 | 500 | 30 |
| Hunter's Sapphire | 1 | 500 | 30 |
| Hunter's Emerald | 1 | 500 | 30 |
| Hunter's Garnet | 1 | 500 | 30 |
| Hunter's Aquamarine | 1 | 500 | 30 |
| Hunter's Peridot | 1 | 500 | 30 |
| Hunter's Amethyst | 1 | 500 | 30 |
| Hunter's Topaz | 1 | 500 | 30 |
| Hunter's Lapis Lazuli | 1 | 500 | 30 |
| Serenity Bandage | 2 | 1000 | 60 |
| Remedy Bandage | 1 | 500 | 30 |
| Panacea Bandage | 1 | 500 | 30 |
| Resurrection Doll | 3 | 1500 | 90 |
| Resilient Corsage | 3 | 1500 | 90 |
| Vajra Corsage | 3 | 1500 | 90 |
| Vigilant Corsage | 2 | 1000 | 60 |
| Dimensional Hourglass | 3 | 1500 | 90 |
| Wicked Stitches | 3 | 1500 | 90 |
| Resolute Lantern | 3 | 1500 | 90 |
| Scorched Clip | 2 | 1000 | 60 |
| Frozen Clip | 2 | 1000 | 60 |
| Cursed Clip | 2 | 1000 | 60 |
| Burning Barrette | 2 | 1000 | 60 |
| Freezing Barrette | 2 | 1000 | 60 |
| Breezy Barrette | 2 | 1000 | 60 |
| Sleepy Tiara | 3 | 1500 | 90 |
| Springy Anklet | 3 | 1500 | 90 |
| Swiftest Boots | 3 | 1500 | 90 |
| Dashing Scarf | 3 | 1500 | 90 |
| Fortune's Coin | 1 | 500 | 30 |
| Scavenger's Coin | 2 | 1000 | 60 |
| Mystical Goblet | 1 | 500 | 30 |
| Plucky Herb Pot | 2 | 1000 | 60 |
| All-Seeing Compass | 3 | 1500 | 90 |
| Conflagrant Regalia | 3 | 1500 | 90 |
| Crystalline Regalia | 3 | 1500 | 90 |
| Fulminous Regalia | 3 | 1500 | 90 |
| Master Merchant's Turban | 3 | 1500 | 90 |
| Trusty Piggy Bank | 3 | 1500 | 90 |
| Meteorite Emblem | 3 | 1500 | 90 |
| Blizzard Emblem | 3 | 1500 | 90 |
| Electroshock Emblem | 3 | 1500 | 90 |
| Treacherous Gloves | 3 | 1500 | 90 |
| Swift Combat Boots | 3 | 1500 | 90 |

#### Lilliputs

| Lilliput | Rarity | Price | Mana |
|---|---:|---:|---:|
| Ratty | 1 | 500 | 30 |
| Ratty S | 1 | 500 | 30 |
| Huey | 1 | 500 | 30 |
| Huey S | 1 | 500 | 30 |
| Sling | 1 | 500 | 30 |
| Sling S | 1 | 500 | 30 |
| Spike | 1 | 500 | 30 |
| Spike S | 1 | 500 | 30 |
| Peck | 1 | 500 | 30 |
| Peck S | 1 | 500 | 30 |
| Doomflap | 1 | 500 | 30 |
| Doomflap S | 1 | 500 | 30 |
| Maverick | 1 | 500 | 30 |
| Maverick S | 1 | 500 | 30 |
| Triptrap | 1 | 500 | 30 |
| Triptrap S | 1 | 500 | 30 |
| Drake | 1 | 500 | 30 |
| Drake S | 1 | 500 | 30 |
| Sparrow | 1 | 500 | 30 |
| Sparrow S | 1 | 500 | 30 |
| Penguin Knight | 1 | 500 | 30 |
| Penguin Knight S | 1 | 500 | 30 |
| Trey | 1 | 500 | 30 |
| Trey S | 1 | 500 | 30 |
| Makeway | 2 | 1000 | 60 |
| Makeway S | 2 | 1000 | 60 |
| Thump | 1 | 500 | 30 |
| Thump S | 1 | 500 | 30 |
| Buzz | 2 | 1000 | 60 |
| Buzz S | 2 | 1000 | 60 |
| Claire | 1 | 500 | 30 |
| Claire S | 1 | 500 | 30 |
| Lionel | 2 | 1000 | 60 |
| Lionel S | 2 | 1000 | 60 |
| Kunoichi | 2 | 1000 | 60 |
| Kunoichi S | 2 | 1000 | 60 |
| Sophie | 2 | 1000 | 60 |
| Sophie S | 2 | 1000 | 60 |
| Victoria | 2 | 1000 | 60 |
| Victoria S | 2 | 1000 | 60 |
| Angela | 2 | 1000 | 60 |
| Angela S | 2 | 1000 | 60 |
| Freya | 3 | 1500 | 90 |
| Freya S | 3 | 1500 | 90 |
| Buttons | 1 | 500 | 30 |
| Buttons S | 1 | 500 | 30 |
| Chuck | 2 | 1000 | 60 |
| Chuck S | 2 | 1000 | 60 |
| Firehouse | 2 | 1000 | 60 |
| Firehouse S | 2 | 1000 | 60 |
| Pierce | 3 | 1500 | 90 |
| Pierce S | 3 | 1500 | 90 |
| Heidi | 2 | 1000 | 60 |
| Heidi S | 2 | 1000 | 60 |
| Waterwheel | 2 | 1000 | 60 |
| Waterwheel S | 2 | 1000 | 60 |
| Felicity | 2 | 1000 | 60 |
| Felicity S | 2 | 1000 | 60 |
| Cog | 1 | 500 | 30 |
| Cog S | 1 | 500 | 30 |
| Bramwell | 3 | 1500 | 90 |
| Bramwell S | 3 | 1500 | 90 |
| Flame Dragon | 2 | 1000 | 60 |
| Flame Dragon S | 2 | 1000 | 60 |
| Frost Dragon | 2 | 1000 | 60 |
| Frost Dragon S | 2 | 1000 | 60 |
| Storm Dragon | 2 | 1000 | 60 |
| Storm Dragon S | 2 | 1000 | 60 |
| Tristan | 3 | 1500 | 90 |
| Tristan S | 3 | 1500 | 90 |
| Tomoe | 3 | 1500 | 90 |
| Tomoe S | 3 | 1500 | 90 |
| Reaper | 3 | 1500 | 90 |
| Reaper S | 3 | 1500 | 90 |
| King | 3 | 1500 | 90 |
| King S | 3 | 1500 | 90 |
| Queen | 3 | 1500 | 90 |
| Queen S | 3 | 1500 | 90 |
| Jack | 3 | 1500 | 90 |
| Jack S | 3 | 1500 | 90 |
| Ace | 3 | 1500 | 90 |
| Ace S | 3 | 1500 | 90 |
| Halvor | 3 | 1500 | 90 |
| Halvor S | 3 | 1500 | 90 |
| Pirate King Kidd | 3 | 1500 | 90 |
| Pirate King Kidd S | 3 | 1500 | 90 |
| Goddess Amelie | 3 | 1500 | 90 |
| Goddess Amelie S | 3 | 1500 | 90 |
| Quickshot | 3 | 1500 | 90 |
| Quickshot S | 3 | 1500 | 90 |
| Oceane | 3 | 1500 | 90 |
| Oceane S | 3 | 1500 | 90 |
| Hanzo | 3 | 1500 | 90 |
| Hanzo S | 3 | 1500 | 90 |

### Shops

Each shop has 6 slots. Each slot rolls one item from its list.

#### Area 1 shop (Hell mode) (`shp_stg_01_hell`)

| Slot | Possible items |
|---:|---|
| 1 | Ruins Key 100% |
| 2 | accessory from pool `ac_01_r` 100% |
| 3 | accessory from pool `ac_01_sr` 100% |
| 4 | Lilliput from pool `al_01_shp` 100% |
| 5 | Lilliput from pool `al_01_shp` 100% |
| 6 | accessory from pool `ac_shp_dlc` 31% (condition 40 DLC1), accessory from pool `ac_shp_dlc` 31% (condition 40 DLC3), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC1), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC3), accessory from pool `ac_01_sr` 0.1%, Lilliput from pool `al_01_shp` 0.1% |

#### Area 1 shop (`shp_stg_01_n`)

| Slot | Possible items |
|---:|---|
| 1 | Herb 80%, Superior Herb 20% |
| 2 | Ruins Key 100% |
| 3 | accessory from pool `ac_01_r` 100% |
| 4 | accessory from pool `ac_01_sr` 50%, Lilliput from pool `al_01_shp` 50% |
| 5 | Lilliput from pool `al_01_shp` 100% |
| 6 | accessory from pool `ac_shp_dlc` 31% (condition 40 DLC1), accessory from pool `ac_shp_dlc` 31% (condition 40 DLC3), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC1), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC3), accessory from pool `ac_01_sr` 0.1%, Lilliput from pool `al_01_shp` 0.1% |

#### Area 2 shop (Hell mode) (`shp_stg_02_hell`)

| Slot | Possible items |
|---:|---|
| 1 | Ruins Key 100% |
| 2 | accessory from pool `ac_01_r` 100% |
| 3 | accessory from pool `ac_01_sr` 100% |
| 4 | Lilliput from pool `al_01_shp` 100% |
| 5 | Lilliput from pool `al_01_shp` 100% |
| 6 | accessory from pool `ac_shp_dlc` 31% (condition 40 DLC1), accessory from pool `ac_shp_dlc` 31% (condition 40 DLC3), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC1), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC3), accessory from pool `ac_01_sr` 0.1%, Lilliput from pool `al_01_shp` 0.1% |

#### Area 2 shop (`shp_stg_02_n`)

| Slot | Possible items |
|---:|---|
| 1 | Superior Herb 50%, Excellent Herb 50% |
| 2 | Ruins Key 100% |
| 3 | accessory from pool `ac_01_r` 100% |
| 4 | accessory from pool `ac_01_sr` 50%, Lilliput from pool `al_01_shp` 50% |
| 5 | Lilliput from pool `al_01_shp` 100% |
| 6 | accessory from pool `ac_shp_dlc` 31% (condition 40 DLC1), accessory from pool `ac_shp_dlc` 31% (condition 40 DLC3), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC1), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC3), accessory from pool `ac_01_sr` 0.1%, Lilliput from pool `al_01_shp` 0.1% |

#### Area 3 shop (Hell mode) (`shp_stg_03_hell`)

| Slot | Possible items |
|---:|---|
| 1 | Ruins Key 100% |
| 2 | accessory from pool `ac_01_r` 100% |
| 3 | accessory from pool `ac_01_sr` 100% |
| 4 | Lilliput from pool `al_01_shp` 100% |
| 5 | Lilliput from pool `al_01_shp` 100% |
| 6 | accessory from pool `ac_shp_dlc` 31% (condition 40 DLC1), accessory from pool `ac_shp_dlc` 31% (condition 40 DLC3), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC1), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC3), accessory from pool `ac_01_sr` 0.1%, Lilliput from pool `al_01_shp` 0.1% |

#### Area 3 shop (`shp_stg_03_n`)

| Slot | Possible items |
|---:|---|
| 1 | Excellent Herb 100% |
| 2 | Ruins Key 100% |
| 3 | accessory from pool `ac_01_sr` 100% |
| 4 | accessory from pool `ac_01_sr` 100% |
| 5 | Lilliput from pool `al_01_shp` 100% |
| 6 | accessory from pool `ac_shp_dlc` 31% (condition 40 DLC1), accessory from pool `ac_shp_dlc` 31% (condition 40 DLC3), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC1), Lilliput from pool `al_shp_dlc` 19% (condition 40 DLC3), accessory from pool `ac_01_sr` 0.1%, Lilliput from pool `al_01_shp` 0.1% |

#### Boss Rush shop 01-01 (`shp_br_01_01`)

| Slot | Possible items |
|---:|---|
| 1 | accessory from pool `ac_shp_br_01_01f` 100% |
| 2 | Lilliput from pool `al_shp_br_01_01f` 100% |
| 3 | accessory from pool `ac_shp_br_01_01i` 100% |
| 4 | Lilliput from pool `al_shp_br_01_01i` 100% |
| 5 | accessory from pool `ac_shp_br_01_01w` 100% |
| 6 | Lilliput from pool `al_shp_br_01_01w` 100% |

#### Boss Rush shop 01-02 (`shp_br_01_02`)

| Slot | Possible items |
|---:|---|
| 1 | Herb 100% |
| 2 | accessory from pool `ac_shp_br_01_02` 100% |
| 3 | accessory from pool `ac_shp_br_01_02` 100% |
| 4 | accessory from pool `ac_shp_br_01_02` 50%, Lilliput from pool `al_shp_br_01_02` 50% |
| 5 | Lilliput from pool `al_shp_br_01_02` 100% |
| 6 | Lilliput from pool `al_shp_br_01_02` 100% |

#### Boss Rush shop 02-01 (`shp_br_02_01`)

| Slot | Possible items |
|---:|---|
| 1 | Superior Herb 100% |
| 2 | accessory from pool `ac_shp_br_02_01` 100% |
| 3 | accessory from pool `ac_shp_br_02_01` 100% |
| 4 | accessory from pool `ac_shp_br_02_01` 50%, Lilliput from pool `al_shp_br_02_01` 50% |
| 5 | Lilliput from pool `al_shp_br_02_01` 100% |
| 6 | Lilliput from pool `al_shp_br_02_01` 100% |

#### Boss Rush shop 03-01 (`shp_br_03_01`)

| Slot | Possible items |
|---:|---|
| 1 | Excellent Herb 100% |
| 2 | accessory from pool `ac_shp_br_03_01` 100% |
| 3 | accessory from pool `ac_shp_br_03_01` 100% |
| 4 | accessory from pool `ac_shp_br_03_01` 50%, Lilliput from pool `al_shp_br_03_01` 50% |
| 5 | Lilliput from pool `al_shp_br_03_01` 100% |
| 6 | Lilliput from pool `al_shp_br_03_01` 100% |

#### Boss Rush shop 11-01 (`shp_br_11_01`)

| Slot | Possible items |
|---:|---|
| 1 | Lilliput from pool `al_shp_br_fix_11` 100% |
| 2 | Lilliput from pool `al_shp_br_fix_12` 100% |
| 3 | Lilliput from pool `al_shp_br_fix_13` 100% |
| 4 | Lilliput from pool `al_shp_br_fix_14` 100% |
| 5 | Lilliput from pool `al_shp_br_fix_15` 100% |
| 6 | Lilliput from pool `al_shp_br_fix_16` 100% |

#### Boss Rush shop 11-02 (`shp_br_11_02`)

| Slot | Possible items |
|---:|---|
| 1 | Lilliput from pool `al_shp_br_fix_21` 100% |
| 2 | Lilliput from pool `al_shp_br_fix_22` 100% |
| 3 | Lilliput from pool `al_shp_br_fix_23` 100% |
| 4 | Lilliput from pool `al_shp_br_fix_24` 100% |
| 5 | Lilliput from pool `al_shp_br_fix_25` 100% |
| 6 | Lilliput from pool `al_shp_br_fix_26` 100% |

#### Boss Rush shop 11-03 (`shp_br_11_03`)

| Slot | Possible items |
|---:|---|
| 1 | accessory from pool `ac_shp_br_fix_31` 100% |
| 2 | accessory from pool `ac_shp_br_fix_32` 100% |
| 3 | accessory from pool `ac_shp_br_fix_33` 100% |
| 4 | accessory from pool `ac_shp_br_fix_34` 100% |
| 5 | accessory from pool `ac_shp_br_fix_35` 100% |
| 6 | accessory from pool `ac_shp_br_fix_36` 100% |

#### Boss Rush shop 11-04 (`shp_br_11_04`)

| Slot | Possible items |
|---:|---|
| 1 | Lilliput from pool `al_shp_br_fix_41` 100% |
| 2 | Lilliput from pool `al_shp_br_fix_42` 100% |
| 3 | Lilliput from pool `al_shp_br_fix_43` 100% |
| 4 | Lilliput from pool `al_shp_br_fix_44` 100% |
| 5 | Lilliput from pool `al_shp_br_fix_45` 100% |
| 6 | Lilliput from pool `al_shp_br_fix_46` 100% |

#### Boss Rush shop 11-05 (`shp_br_11_05`)

| Slot | Possible items |
|---:|---|
| 1 | accessory from pool `ac_shp_br_fix_51` 100% |
| 2 | accessory from pool `ac_shp_br_fix_52` 100% |
| 3 | accessory from pool `ac_shp_br_fix_53` 100% |
| 4 | accessory from pool `ac_shp_br_fix_54` 100% |
| 5 | accessory from pool `ac_shp_br_fix_55` 100% |
| 6 | accessory from pool `ac_shp_br_fix_56` 100% |

#### Boss Rush shop 11-06 (`shp_br_11_06`)

| Slot | Possible items |
|---:|---|
| 1 | Lilliput from pool `al_shp_br_fix_61` 100% |
| 2 | Lilliput from pool `al_shp_br_fix_62` 100% |
| 3 | Lilliput from pool `al_shp_br_fix_63` 100% |
| 4 | Lilliput from pool `al_shp_br_fix_64` 100% |
| 5 | Lilliput from pool `al_shp_br_fix_65` 100% |
| 6 | Lilliput from pool `al_shp_br_fix_66` 100% |

#### Boss Rush shop 11-07 (`shp_br_11_07`)

| Slot | Possible items |
|---:|---|
| 1 | accessory from pool `ac_shp_br_fix_71` 100% |
| 2 | accessory from pool `ac_shp_br_fix_72` 100% |
| 3 | accessory from pool `ac_shp_br_fix_73` 100% |
| 4 | accessory from pool `ac_shp_br_fix_74` 100% |
| 5 | accessory from pool `ac_shp_br_fix_75` 100% |
| 6 | accessory from pool `ac_shp_br_fix_76` 100% |

### Chests, cauldrons and room rewards

A loot table is a list of rolls, and each roll picks one entry. "Found in" is the kind of object that uses the table.

#### `tbl_01_alc_acc`

Found in: accessory cauldron.

| Roll | Result |
|---:|---|
| 1 | accessory from pool `ac_01_alc` 100% |
| 2 | accessory from pool `ac_01_alc` 100% |
| 3 | accessory from pool `ac_01_alc` 100% |

#### `tbl_01_alc_smn`

Found in: Lilliput cauldron.

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_01_alc` 100% |
| 2 | Lilliput from pool `al_01_alc` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_01_big`

Found in: big chest (ChrTre3), locked chest (ChrTre7).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_01_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Herb 40%, Ruins Key 25%, Avatar Energy 25%, Superior Herb 10% |

#### `tbl_01_bos`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 500 mana 100% |
| 2 | accessory from pool `ac_01_sr` 100% |
| 3 | Lilliput from pool `al_01_sr` 100% |
| 4 | Herb 50% (not Hell mode), Avatar Energy 50% (Hell mode) |
| 5 | Gate Element 100% |
| 6 | Gate Element 100% |

#### `tbl_01_cry_2`

Found in: crystal (ChrCry0).

| Roll | Result |
|---:|---|
| 1 | Red Crystal 33%, Blue Crystal 33%, Green Crystal 33% |
| 2 | Red Crystal 33%, Blue Crystal 33%, Green Crystal 33% |

#### `tbl_01_cry_3`

Found in: crystal (ChrCry0).

| Roll | Result |
|---:|---|
| 1 | Red Crystal 33%, Blue Crystal 33%, Green Crystal 33% |
| 2 | Red Crystal 33%, Blue Crystal 33%, Green Crystal 33% |
| 3 | Red Crystal 33%, Blue Crystal 33%, Green Crystal 33% |

#### `tbl_01_exp`

Found in: chest (ChrTre4), locked chest (ChrTre5).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_01_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 100% |

#### `tbl_01_mbos`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 200 mana 100% |
| 2 | Lilliput from pool `al_01_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 3 | Herb 50% (not Hell mode), Avatar Energy 50% (Hell mode) |
| 4 | Gate Element 100% |

#### `tbl_01_mns`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_01_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Ruins Key 50%, Avatar Energy 50% |

#### `tbl_01_n`

Found in: chest (ChrTre0).

| Roll | Result |
|---:|---|
| 1 | 30 gold 70%, 60 gold 20%, Herb 6%, Avatar Energy 2%, Ruins Key 2% |

#### `tbl_01_obj_big`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_01_sr` 100% |
| 2 | accessory from pool `ac_01_sr` 100% |

#### `tbl_01_r`

Found in: chest (ChrTre1).

| Roll | Result |
|---:|---|
| 1 | accessory from pool `ac_01_r` 50%, Lilliput from pool `al_01_r` 40%, Ruins Key 5%, Avatar Energy 5% |

#### `tbl_01_sr`

Found in: chest (ChrTre4), locked chest (ChrTre5).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_01_sr` 50%, accessory from pool `ac_01_sr` 50% |

#### `tbl_02_big`

Found in: big chest (ChrTre3), locked chest (ChrTre7).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_02_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Superior Herb 50%, Ruins Key 25%, Avatar Energy 25% |

#### `tbl_02_bos`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 500 mana 100% |
| 2 | accessory from pool `ac_01_sr` 100% |
| 3 | Lilliput from pool `al_02_sr` 100% |
| 4 | Superior Herb 50% (not Hell mode), Avatar Energy 50% (Hell mode) |
| 5 | Gate Element 100% |
| 6 | Gate Element 100% |

#### `tbl_02_exp`

Found in: chest (ChrTre4), locked chest (ChrTre5).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_02_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 100% |

#### `tbl_02_mbos`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 200 mana 100% |
| 2 | Lilliput from pool `al_02_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 3 | Superior Herb 50% (not Hell mode), Avatar Energy 50% (Hell mode) |
| 4 | Gate Element 100% |

#### `tbl_02_mns`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_02_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Ruins Key 50%, Avatar Energy 50% |

#### `tbl_02_n`

Found in: chest (ChrTre0).

| Roll | Result |
|---:|---|
| 1 | 30 gold 70%, 60 gold 20%, Herb 3%, Superior Herb 3%, Avatar Energy 2%, Ruins Key 2% |

#### `tbl_02_obj_big`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_02_sr` 100% |
| 2 | accessory from pool `ac_01_sr` 100% |

#### `tbl_02_r`

Found in: chest (ChrTre1).

| Roll | Result |
|---:|---|
| 1 | accessory from pool `ac_01_r` 50%, Lilliput from pool `al_02_r` 40%, Ruins Key 5%, Avatar Energy 5% |

#### `tbl_02_sr`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_02_sr` 50%, accessory from pool `ac_01_sr` 50% |

#### `tbl_03_big`

Found in: big chest (ChrTre3), locked chest (ChrTre7).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_03_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Superior Herb 40%, Ruins Key 25%, Avatar Energy 25%, Excellent Herb 10% |

#### `tbl_03_bos`

| Roll | Result |
|---:|---|
| 1 | 500 mana 100% |
| 2 | accessory from pool `ac_01_sr` 100% |
| 3 | Lilliput from pool `al_03_sr` 100% |
| 4 | Excellent Herb 50% (not Hell mode), Avatar Energy 50% (Hell mode) |
| 5 | Gate Element 100% |
| 6 | Gate Element 100% |

#### `tbl_03_exp`

Found in: chest (ChrTre4), locked chest (ChrTre5).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_03_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 100% |

#### `tbl_03_mbos`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 200 mana 100% |
| 2 | Lilliput from pool `al_03_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 3 | Excellent Herb 50% (not Hell mode), Avatar Energy 50% (Hell mode) |
| 4 | Gate Element 100% |

#### `tbl_03_mns`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_03_sr` 50%, accessory from pool `ac_01_sr` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Ruins Key 50%, Avatar Energy 50% |

#### `tbl_03_n`

Found in: chest (ChrTre0).

| Roll | Result |
|---:|---|
| 1 | 30 gold 70%, 60 gold 20%, Superior Herb 6%, Avatar Energy 2%, Ruins Key 2% |

#### `tbl_03_obj_big`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_03_sr` 100% |
| 2 | accessory from pool `ac_01_sr` 100% |

#### `tbl_03_r`

Found in: chest (ChrTre1).

| Roll | Result |
|---:|---|
| 1 | accessory from pool `ac_01_r` 50%, Lilliput from pool `al_03_r` 40%, Ruins Key 5%, Avatar Energy 5% |

#### `tbl_03_sr`

Found in: locked chest (ChrTre5), chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_03_sr` 50%, accessory from pool `ac_01_sr` 50% |

#### `tbl_br_01_01`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 20 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_01_02`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_02_01`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 20 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_02_02`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_03_01`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 20 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_03_02`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_04_01`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_04_02`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_04_03`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_05_01`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_05_02`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_05_03`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_05_04`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_05_05`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_05_06`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | accessory from pool `ac_tre_br_01` 100% |
| 3 | Lilliput from pool `al_01_alc` 100% |

#### `tbl_br_11_01`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | Superior Herb 100% |
| 3 | Avatar Energy 100% |

#### `tbl_br_11_02`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | Superior Herb 100% |
| 3 | Avatar Energy 100% |

#### `tbl_br_11_03`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | Superior Herb 100% |
| 3 | Avatar Energy 100% |

#### `tbl_br_11_04`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | Superior Herb 100% |
| 3 | Avatar Energy 100% |

#### `tbl_br_11_05`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | Superior Herb 100% |
| 3 | Avatar Energy 100% |

#### `tbl_br_11_06`

Found in: chest (ChrTre4).

| Roll | Result |
|---:|---|
| 1 | 50 mana 100% |
| 2 | Superior Herb 100% |
| 3 | Avatar Energy 100% |

#### `tbl_em_fire_cha`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_fire_cha` 50%, accessory from pool `ac_fire_cha` 50% |
| 2 | 50 mana 100% |
| 3 | 100 gold 100% |

#### `tbl_em_fire_def`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_fire_def` 50%, accessory from pool `ac_fire_def` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Ruins Key 50%, Avatar Energy 50% |

#### `tbl_em_ice_cha`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_ice_cha` 50%, accessory from pool `ac_ice_cha` 50% |
| 2 | 50 mana 100% |
| 3 | 100 gold 100% |

#### `tbl_em_ice_def`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_ice_def` 50%, accessory from pool `ac_ice_def` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Ruins Key 50%, Avatar Energy 50% |

#### `tbl_em_wind_cha`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_wind_cha` 50%, accessory from pool `ac_wind_cha` 50% |
| 2 | 50 mana 100% |
| 3 | 100 gold 100% |

#### `tbl_em_wind_def`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_wind_def` 50%, accessory from pool `ac_wind_def` 50% |
| 2 | 100 gold 70%, 50 mana 30% |
| 3 | Ruins Key 50%, Avatar Energy 50% |

#### `tbl_hell_pt_01`

Found in: chest (ChrTre1).

| Roll | Result |
|---:|---|
| 1 | Avatar Energy 100% |

#### `tbl_Stre`

Found in: locked chest (ChrTre8).

| Roll | Result |
|---:|---|
| 1 | 200 gold 70%, 100 mana 30% |
| 2 | Lilliput from pool `al_Stre_r` 100% |
| 3 | Lilliput from pool `al_Stre_sr` 100% |
| 4 | accessory from pool `ac_Stre_r` 100% |
| 5 | accessory from pool `ac_Stre_sr` 100% |

#### `tbl_tutorial`

Found in: big chest (ChrTre3).

| Roll | Result |
|---:|---|
| 1 | Lilliput from pool `al_tutorial_01` 100% |
| 2 | Lilliput from pool `al_tutorial_01` 100% |
| 3 | Lilliput from pool `al_tutorial_02` 100% |
| 4 | Lilliput from pool `al_tutorial_02` 100% |

#### Other loot lists

Lists that no table above points to (rewards placed directly in Boss Rush rooms, Hell mode replacements, the tutorial).

| List | Result |
|---|---|
| `lot_hell_replace` | accessory from pool `ac_01_alc` 100% |
| `lot0003` | Zeal Bracelet III 100% |
| `lot0004` | Red Crystal 33%, Blue Crystal 33%, Green Crystal 33% |
| `lot0005` | Herb 100% |

### Accessory pools

When a roll says "accessory from pool X", it picks from this list.

| Pool | Accessories |
|---|---|
| `ac_01_r` | Life Brooch I 1.4%, Icicle Amulet I 1.4%, Thunderbolt Amulet I 1.4%, Blazing Talisman I 1.4%, Glacial Talisman I 1.4%, Charged Talisman I 1.4%, Hunter's Moonstone 1.4%, Hunter's Opal 1.4%, Hunter's Diamond 1.4%, Hunter's Ruby 1.4%, Combustion Amulet I 1.4%, Hunter's Sapphire 1.4%, Hunter's Garnet 1.4%, Hunter's Aquamarine 1.4%, Hunter's Peridot 1.4%, Hunter's Amethyst 1.4%, Hunter's Topaz 1.4%, Hunter's Lapis Lazuli 1.4%, Panacea Bandage 1.4%, Fortune's Coin 1.4%, Mystical Goblet 1.4%, Hunter's Emerald 1.4%, Aeroblast Charm I 1.4%, Remedy Bandage 1.4%, Pyroblast Charm I 1.4%, Cryoblast Charm I 1.4%, Vigor Brooch I 1.4%, Mighty Bracelet I 1.4%, Fierce Bracelet I 1.4%, Critical Bracelet I 1.4%, Dire Bracelet I 1.4%, Zeal Bracelet I 1.4%, Fury Bracelet I 1.4%, Inferno Ring I 1.4%, Blizzard Ring I 1.4%, Durable Brooch I 1.4%, Igniguard Ring I 1.4%, Tempest Ring I 1.4%, Frostguard Earring I 1.4%, Scaldguard Earring I 1.4%, Windscar Earring I 1.4%, Windguard Earring I 1.4%, Scalding Earring I 1.4%, Aeroguard Ring I 1.4%, Glaciguard Ring I 1.4%, Frostbite Earring I 1.4%, Pyroblast Charm II 0.9%, Glacial Talisman II 0.9%, Aeroblast Charm II 0.9%, Combustion Amulet II 0.9%, Icicle Amulet II 0.9%, Thunderbolt Amulet II 0.9%, Blazing Talisman II 0.9%, Cryoblast Charm II 0.9%, Scorched Clip 0.9%, Serenity Bandage 0.9%, Vigilant Corsage 0.9%, Frozen Clip 0.9%, Cursed Clip 0.9%, Burning Barrette 0.9%, Freezing Barrette 0.9%, Windguard Earring II 0.9%, Breezy Barrette 0.9%, Charged Talisman II 0.9%, Frostguard Earring II 0.9%, Fury Bracelet II 0.9%, Windscar Earring II 0.9%, Scavenger's Coin 0.9%, Life Brooch II 0.9%, Vigor Brooch II 0.9%, Durable Brooch II 0.9%, Mighty Bracelet II 0.9%, Fierce Bracelet II 0.9%, Critical Bracelet II 0.9%, Dire Bracelet II 0.9%, Zeal Bracelet II 0.9%, Inferno Ring II 0.9%, Blizzard Ring II 0.9%, Tempest Ring II 0.9%, Igniguard Ring II 0.9%, Glaciguard Ring II 0.9%, Aeroguard Ring II 0.9%, Scalding Earring II 0.9%, Frostbite Earring II 0.9%, Scaldguard Earring II 0.9%, Plucky Herb Pot 0.9% |
| `ac_01_sr` | Life Brooch II 1.4%, Cryoblast Charm II 1.4%, Aeroblast Charm II 1.4%, Combustion Amulet II 1.4%, Icicle Amulet II 1.4%, Thunderbolt Amulet II 1.4%, Blazing Talisman II 1.4%, Glacial Talisman II 1.4%, Charged Talisman II 1.4%, Serenity Bandage 1.4%, Vigilant Corsage 1.4%, Scorched Clip 1.4%, Frozen Clip 1.4%, Cursed Clip 1.4%, Freezing Barrette 1.4%, Breezy Barrette 1.4%, Scavenger's Coin 1.4%, Plucky Herb Pot 1.4%, Pyroblast Charm II 1.4%, Windguard Earring II 1.4%, Burning Barrette 1.4%, Scaldguard Earring II 1.4%, Frostguard Earring II 1.4%, Vigor Brooch II 1.4%, Durable Brooch II 1.4%, Fierce Bracelet II 1.4%, Critical Bracelet II 1.4%, Dire Bracelet II 1.4%, Zeal Bracelet II 1.4%, Fury Bracelet II 1.4%, Mighty Bracelet II 1.4%, Blizzard Ring II 1.4%, Tempest Ring II 1.4%, Igniguard Ring II 1.4%, Glaciguard Ring II 1.4%, Aeroguard Ring II 1.4%, Scalding Earring II 1.4%, Frostbite Earring II 1.4%, Inferno Ring II 1.4%, Windscar Earring II 1.4%, Resilient Corsage 0.7%, Resurrection Doll 0.7%, Charged Talisman III 0.7%, Glacial Talisman III 0.7%, Blazing Talisman III 0.7%, Thunderbolt Amulet III 0.7%, Cryoblast Charm III 0.7%, Combustion Amulet III 0.7%, Aeroblast Charm III 0.7%, Pyroblast Charm III 0.7%, Windguard Earring III 0.7%, Vajra Corsage 0.7%, Frostguard Earring III 0.7%, Icicle Amulet III 0.7%, Dimensional Hourglass 0.7%, Crystalline Regalia 0.7%, Resolute Lantern 0.7%, Sleepy Tiara 0.7%, Springy Anklet 0.7%, Swiftest Boots 0.7%, Dashing Scarf 0.7%, All-Seeing Compass 0.7%, Conflagrant Regalia 0.7%, Fulminous Regalia 0.7%, Master Merchant's Turban 0.7%, Trusty Piggy Bank 0.7%, Meteorite Emblem 0.7%, Blizzard Emblem 0.7%, Electroshock Emblem 0.7%, Scaldguard Earring III 0.7%, Wicked Stitches 0.7%, Windscar Earring III 0.7%, Zeal Bracelet + 0.7%, Scalding Earring III 0.7%, Life Brooch III 0.7%, Vigor Brooch III 0.7%, Durable Brooch III 0.7%, Mighty Bracelet III 0.7%, Mighty Bracelet + 0.7%, Fierce Bracelet III 0.7%, Fierce Bracelet + 0.7%, Critical Bracelet III 0.7%, Critical Bracelet + 0.7%, Dire Bracelet III 0.7%, Dire Bracelet + 0.7%, Zeal Bracelet III 0.7%, Treacherous Gloves 0.7%, Fury Bracelet III 0.7%, Frostbite Earring III 0.7%, Fury Bracelet + 0.7%, Inferno Ring + 0.7%, Tenacity Ring 0.7%, Melee Ring 0.7%, Blizzard Ring III 0.7%, Blizzard Ring + 0.7%, Deadly Ring 0.7%, Hawkeye Ring 0.7%, Tempest Ring III 0.7%, Tempest Ring + 0.7%, Float Ring 0.7%, Chain Ring 0.7%, Igniguard Ring III 0.7%, Glaciguard Ring III 0.7%, Aeroguard Ring III 0.7%, Inferno Ring III 0.7%, Swift Combat Boots 0.7% |
| `ac_01_alc` | Life Brooch I 1.1%, Icicle Amulet I 1.1%, Thunderbolt Amulet I 1.1%, Blazing Talisman I 1.1%, Glacial Talisman I 1.1%, Charged Talisman I 1.1%, Hunter's Moonstone 1.1%, Hunter's Opal 1.1%, Hunter's Ruby 1.1%, Hunter's Sapphire 1.1%, Combustion Amulet I 1.1%, Hunter's Emerald 1.1%, Hunter's Aquamarine 1.1%, Hunter's Peridot 1.1%, Hunter's Amethyst 1.1%, Hunter's Topaz 1.1%, Hunter's Lapis Lazuli 1.1%, Remedy Bandage 1.1%, Panacea Bandage 1.1%, Fortune's Coin 1.1%, Mystical Goblet 1.1%, Hunter's Garnet 1.1%, Aeroblast Charm I 1.1%, Hunter's Diamond 1.1%, Pyroblast Charm I 1.1%, Vigor Brooch I 1.1%, Cryoblast Charm I 1.1%, Mighty Bracelet I 1.1%, Fierce Bracelet I 1.1%, Critical Bracelet I 1.1%, Dire Bracelet I 1.1%, Zeal Bracelet I 1.1%, Fury Bracelet I 1.1%, Inferno Ring I 1.1%, Blizzard Ring I 1.1%, Durable Brooch I 1.1%, Igniguard Ring I 1.1%, Tempest Ring I 1.1%, Windguard Earring I 1.1%, Scaldguard Earring I 1.1%, Windscar Earring I 1.1%, Frostguard Earring I 1.1%, Scalding Earring I 1.1%, Aeroguard Ring I 1.1%, Glaciguard Ring I 1.1%, Frostbite Earring I 1.1%, Glacial Talisman II 0.7%, Cryoblast Charm II 0.7%, Aeroblast Charm II 0.7%, Combustion Amulet II 0.7%, Icicle Amulet II 0.7%, Thunderbolt Amulet II 0.7%, Blazing Talisman II 0.7%, Serenity Bandage 0.7%, Burning Barrette 0.7%, Scorched Clip 0.7%, Frozen Clip 0.7%, Cursed Clip 0.7%, Freezing Barrette 0.7%, Breezy Barrette 0.7%, Scavenger's Coin 0.7%, Plucky Herb Pot 0.7%, Pyroblast Charm II 0.7%, Vigilant Corsage 0.7%, Windguard Earring II 0.7%, Charged Talisman II 0.7%, Scaldguard Earring II 0.7%, Frostguard Earring II 0.7%, Life Brooch II 0.7%, Vigor Brooch II 0.7%, Durable Brooch II 0.7%, Fierce Bracelet II 0.7%, Critical Bracelet II 0.7%, Dire Bracelet II 0.7%, Zeal Bracelet II 0.7%, Fury Bracelet II 0.7%, Mighty Bracelet II 0.7%, Blizzard Ring II 0.7%, Tempest Ring II 0.7%, Igniguard Ring II 0.7%, Glaciguard Ring II 0.7%, Aeroguard Ring II 0.7%, Scalding Earring II 0.7%, Frostbite Earring II 0.7%, Inferno Ring II 0.7%, Windscar Earring II 0.7%, Frostguard Earring III 0.4%, Resurrection Doll 0.4%, Charged Talisman III 0.4%, Glacial Talisman III 0.4%, Blazing Talisman III 0.4%, Thunderbolt Amulet III 0.4%, Cryoblast Charm III 0.4%, Combustion Amulet III 0.4%, Aeroblast Charm III 0.4%, Pyroblast Charm III 0.4%, Windguard Earring III 0.4%, Resilient Corsage 0.4%, Icicle Amulet III 0.4%, Vajra Corsage 0.4%, Crystalline Regalia 0.4%, Wicked Stitches 0.4%, Electroshock Emblem 0.4%, Blizzard Emblem 0.4%, Meteorite Emblem 0.4%, Trusty Piggy Bank 0.4%, Master Merchant's Turban 0.4%, Fulminous Regalia 0.4%, Dimensional Hourglass 0.4%, Scaldguard Earring III 0.4%, All-Seeing Compass 0.4%, Dashing Scarf 0.4%, Swiftest Boots 0.4%, Springy Anklet 0.4%, Sleepy Tiara 0.4%, Resolute Lantern 0.4%, Conflagrant Regalia 0.4%, Windscar Earring III 0.4%, Hawkeye Ring 0.4%, Scalding Earring III 0.4%, Treacherous Gloves 0.4%, Life Brooch III 0.4%, Vigor Brooch III 0.4%, Durable Brooch III 0.4%, Mighty Bracelet III 0.4%, Mighty Bracelet + 0.4%, Fierce Bracelet III 0.4%, Fierce Bracelet + 0.4%, Critical Bracelet III 0.4%, Critical Bracelet + 0.4%, Dire Bracelet III 0.4%, Dire Bracelet + 0.4%, Zeal Bracelet III 0.4%, Zeal Bracelet + 0.4%, Frostbite Earring III 0.4%, Fury Bracelet III 0.4%, Inferno Ring III 0.4%, Inferno Ring + 0.4%, Tenacity Ring 0.4%, Melee Ring 0.4%, Blizzard Ring III 0.4%, Blizzard Ring + 0.4%, Deadly Ring 0.4%, Tempest Ring III 0.4%, Tempest Ring + 0.4%, Float Ring 0.4%, Chain Ring 0.4%, Igniguard Ring III 0.4%, Glaciguard Ring III 0.4%, Aeroguard Ring III 0.4%, Fury Bracelet + 0.4%, Swift Combat Boots 0.4% |
| `ac_glowpot_01` | Life Brooch I 2.2%, Icicle Amulet I 2.2%, Thunderbolt Amulet I 2.2%, Blazing Talisman I 2.2%, Glacial Talisman I 2.2%, Charged Talisman I 2.2%, Hunter's Moonstone 2.2%, Hunter's Opal 2.2%, Hunter's Diamond 2.2%, Hunter's Ruby 2.2%, Hunter's Sapphire 2.2%, Hunter's Emerald 2.2%, Hunter's Garnet 2.2%, Hunter's Aquamarine 2.2%, Hunter's Peridot 2.2%, Hunter's Amethyst 2.2%, Hunter's Topaz 2.2%, Hunter's Lapis Lazuli 2.2%, Remedy Bandage 2.2%, Panacea Bandage 2.2%, Combustion Amulet I 2.2%, Aeroblast Charm I 2.2%, Cryoblast Charm I 2.2%, Pyroblast Charm I 2.2%, Vigor Brooch I 2.2%, Durable Brooch I 2.2%, Mighty Bracelet I 2.2%, Fierce Bracelet I 2.2%, Critical Bracelet I 2.2%, Dire Bracelet I 2.2%, Zeal Bracelet I 2.2%, Fury Bracelet I 2.2%, Inferno Ring I 2.2%, Fortune's Coin 2.2%, Blizzard Ring I 2.2%, Igniguard Ring I 2.2%, Glaciguard Ring I 2.2%, Aeroguard Ring I 2.2%, Scalding Earring I 2.2%, Frostbite Earring I 2.2%, Windscar Earring I 2.2%, Scaldguard Earring I 2.2%, Frostguard Earring I 2.2%, Windguard Earring I 2.2%, Tempest Ring I 2.2%, Mystical Goblet 2.2% |
| `ac_glowpot_02` | Life Brooch II 2.5%, Cryoblast Charm II 2.5%, Aeroblast Charm II 2.5%, Combustion Amulet II 2.5%, Icicle Amulet II 2.5%, Thunderbolt Amulet II 2.5%, Blazing Talisman II 2.5%, Glacial Talisman II 2.5%, Pyroblast Charm II 2.5%, Charged Talisman II 2.5%, Vigilant Corsage 2.5%, Scorched Clip 2.5%, Frozen Clip 2.5%, Cursed Clip 2.5%, Burning Barrette 2.5%, Freezing Barrette 2.5%, Breezy Barrette 2.5%, Serenity Bandage 2.5%, Windguard Earring II 2.5%, Frostguard Earring II 2.5%, Scaldguard Earring II 2.5%, Vigor Brooch II 2.5%, Durable Brooch II 2.5%, Mighty Bracelet II 2.5%, Fierce Bracelet II 2.5%, Critical Bracelet II 2.5%, Dire Bracelet II 2.5%, Zeal Bracelet II 2.5%, Fury Bracelet II 2.5%, Inferno Ring II 2.5%, Blizzard Ring II 2.5%, Tempest Ring II 2.5%, Igniguard Ring II 2.5%, Glaciguard Ring II 2.5%, Aeroguard Ring II 2.5%, Scalding Earring II 2.5%, Frostbite Earring II 2.5%, Windscar Earring II 2.5%, Scavenger's Coin 2.5%, Plucky Herb Pot 2.5% |
| `ac_glowpot_03` | Life Brooch III 1.5%, Windguard Earring III 1.5%, Pyroblast Charm III 1.5%, Cryoblast Charm III 1.5%, Aeroblast Charm III 1.5%, Combustion Amulet III 1.5%, Icicle Amulet III 1.5%, Thunderbolt Amulet III 1.5%, Blazing Talisman III 1.5%, Glacial Talisman III 1.5%, Charged Talisman III 1.5%, Resurrection Doll 1.5%, Resilient Corsage 1.5%, Vajra Corsage 1.5%, Dimensional Hourglass 1.5%, Wicked Stitches 1.5%, Resolute Lantern 1.5%, Sleepy Tiara 1.5%, Springy Anklet 1.5%, Swiftest Boots 1.5%, Dashing Scarf 1.5%, All-Seeing Compass 1.5%, Conflagrant Regalia 1.5%, Crystalline Regalia 1.5%, Fulminous Regalia 1.5%, Master Merchant's Turban 1.5%, Trusty Piggy Bank 1.5%, Meteorite Emblem 1.5%, Blizzard Emblem 1.5%, Electroshock Emblem 1.5%, Frostguard Earring III 1.5%, Scaldguard Earring III 1.5%, Windscar Earring III 1.5%, Frostbite Earring III 1.5%, Vigor Brooch III 1.5%, Durable Brooch III 1.5%, Mighty Bracelet III 1.5%, Mighty Bracelet + 1.5%, Fierce Bracelet III 1.5%, Fierce Bracelet + 1.5%, Critical Bracelet III 1.5%, Critical Bracelet + 1.5%, Dire Bracelet III 1.5%, Dire Bracelet + 1.5%, Zeal Bracelet III 1.5%, Zeal Bracelet + 1.5%, Fury Bracelet III 1.5%, Fury Bracelet + 1.5%, Treacherous Gloves 1.5%, Inferno Ring III 1.5%, Tenacity Ring 1.5%, Melee Ring 1.5%, Blizzard Ring III 1.5%, Blizzard Ring + 1.5%, Deadly Ring 1.5%, Hawkeye Ring 1.5%, Tempest Ring III 1.5%, Tempest Ring + 1.5%, Float Ring 1.5%, Chain Ring 1.5%, Igniguard Ring III 1.5%, Glaciguard Ring III 1.5%, Aeroguard Ring III 1.5%, Scalding Earring III 1.5%, Inferno Ring + 1.5%, Swift Combat Boots 1.5% |
| `ac_test_rare_01` | Zeal Bracelet + 100% |
| `ac_test_rare_02` | Blizzard Ring + 100% |
| `ac_test_rare_03` | Hunter's Lapis Lazuli 100% |
| `ac_test_perk` | All-Seeing Compass 17%, Springy Anklet 17%, Swiftest Boots 17%, Dimensional Hourglass 17%, Wicked Stitches 17%, Sleepy Tiara 17% |
| `ac_fire_def` | Mighty Bracelet I 3.7%, Fierce Bracelet I 3.7%, Inferno Ring I 3.7%, Igniguard Ring I 3.7%, Scalding Earring I 3.7%, Scaldguard Earring I 3.7%, Pyroblast Charm I 3.7%, Combustion Amulet I 3.7%, Blazing Talisman I 3.7%, Hunter's Ruby 3.7%, Hunter's Garnet 3.7%, Burning Barrette 2.8%, Scorched Clip 2.8%, Blazing Talisman II 2.8%, Pyroblast Charm II 2.8%, Scaldguard Earring II 2.8%, Combustion Amulet II 2.8%, Igniguard Ring II 2.8%, Inferno Ring II 2.8%, Fierce Bracelet II 2.8%, Mighty Bracelet II 2.8%, Scalding Earring II 2.8%, Blazing Talisman III 1.8%, Combustion Amulet III 1.8%, Pyroblast Charm III 1.8%, Scaldguard Earring III 1.8%, Scalding Earring III 1.8%, Igniguard Ring III 1.8%, Melee Ring 1.8%, Inferno Ring + 1.8%, Inferno Ring III 1.8%, Fierce Bracelet + 1.8%, Fierce Bracelet III 1.8%, Mighty Bracelet + 1.8%, Mighty Bracelet III 1.8%, Conflagrant Regalia 1.8%, Tenacity Ring 1.8%, Meteorite Emblem 1.8% |
| `ac_fire_cha` | Mighty Bracelet II 4.6%, Burning Barrette 4.6%, Scorched Clip 4.6%, Combustion Amulet II 4.6%, Pyroblast Charm II 4.6%, Blazing Talisman II 4.6%, Scalding Earring II 4.6%, Igniguard Ring II 4.6%, Inferno Ring II 4.6%, Fierce Bracelet II 4.6%, Scaldguard Earring II 4.6%, Igniguard Ring III 3.1%, Blazing Talisman III 3.1%, Combustion Amulet III 3.1%, Pyroblast Charm III 3.1%, Scaldguard Earring III 3.1%, Scalding Earring III 3.1%, Melee Ring 3.1%, Fierce Bracelet III 3.1%, Inferno Ring + 3.1%, Inferno Ring III 3.1%, Fierce Bracelet + 3.1%, Conflagrant Regalia 3.1%, Mighty Bracelet + 3.1%, Mighty Bracelet III 3.1%, Tenacity Ring 3.1%, Meteorite Emblem 3.1% |
| `ac_ice_def` | Critical Bracelet I 3.7%, Dire Bracelet I 3.7%, Blizzard Ring I 3.7%, Glaciguard Ring I 3.7%, Frostbite Earring I 3.7%, Frostguard Earring I 3.7%, Cryoblast Charm I 3.7%, Icicle Amulet I 3.7%, Glacial Talisman I 3.7%, Hunter's Sapphire 3.7%, Hunter's Aquamarine 3.7%, Freezing Barrette 2.8%, Frozen Clip 2.8%, Glacial Talisman II 2.8%, Cryoblast Charm II 2.8%, Frostguard Earring II 2.8%, Icicle Amulet II 2.8%, Glaciguard Ring II 2.8%, Blizzard Ring II 2.8%, Dire Bracelet II 2.8%, Critical Bracelet II 2.8%, Frostbite Earring II 2.8%, Glacial Talisman III 1.8%, Icicle Amulet III 1.8%, Cryoblast Charm III 1.8%, Frostguard Earring III 1.8%, Frostbite Earring III 1.8%, Glaciguard Ring III 1.8%, Hawkeye Ring 1.8%, Blizzard Ring + 1.8%, Blizzard Ring III 1.8%, Dire Bracelet + 1.8%, Dire Bracelet III 1.8%, Critical Bracelet + 1.8%, Critical Bracelet III 1.8%, Crystalline Regalia 1.8%, Deadly Ring 1.8%, Blizzard Emblem 1.8% |
| `ac_ice_cha` | Critical Bracelet II 4.6%, Freezing Barrette 4.6%, Frozen Clip 4.6%, Icicle Amulet II 4.6%, Cryoblast Charm II 4.6%, Glacial Talisman II 4.6%, Frostbite Earring II 4.6%, Glaciguard Ring II 4.6%, Blizzard Ring II 4.6%, Dire Bracelet II 4.6%, Frostguard Earring II 4.6%, Glaciguard Ring III 3.1%, Glacial Talisman III 3.1%, Icicle Amulet III 3.1%, Cryoblast Charm III 3.1%, Frostguard Earring III 3.1%, Frostbite Earring III 3.1%, Hawkeye Ring 3.1%, Dire Bracelet III 3.1%, Blizzard Ring + 3.1%, Blizzard Ring III 3.1%, Dire Bracelet + 3.1%, Crystalline Regalia 3.1%, Critical Bracelet + 3.1%, Critical Bracelet III 3.1%, Deadly Ring 3.1%, Blizzard Emblem 3.1% |
| `ac_wind_def` | Zeal Bracelet I 3.7%, Fury Bracelet I 3.7%, Tempest Ring I 3.7%, Aeroguard Ring I 3.7%, Windscar Earring I 3.7%, Windguard Earring I 3.7%, Aeroblast Charm I 3.7%, Thunderbolt Amulet I 3.7%, Charged Talisman I 3.7%, Hunter's Emerald 3.7%, Hunter's Peridot 3.7%, Breezy Barrette 2.8%, Cursed Clip 2.8%, Charged Talisman II 2.8%, Aeroblast Charm II 2.8%, Windguard Earring II 2.8%, Thunderbolt Amulet II 2.8%, Aeroguard Ring II 2.8%, Tempest Ring II 2.8%, Fury Bracelet II 2.8%, Zeal Bracelet II 2.8%, Windscar Earring II 2.8%, Charged Talisman III 1.8%, Thunderbolt Amulet III 1.8%, Aeroblast Charm III 1.8%, Windguard Earring III 1.8%, Windscar Earring III 1.8%, Aeroguard Ring III 1.8%, Chain Ring 1.8%, Tempest Ring + 1.8%, Tempest Ring III 1.8%, Fury Bracelet + 1.8%, Fury Bracelet III 1.8%, Zeal Bracelet + 1.8%, Zeal Bracelet III 1.8%, Fulminous Regalia 1.8%, Float Ring 1.8%, Electroshock Emblem 1.8% |
| `ac_wind_cha` | Zeal Bracelet II 4.6%, Breezy Barrette 4.6%, Cursed Clip 4.6%, Thunderbolt Amulet II 4.6%, Aeroblast Charm II 4.6%, Charged Talisman II 4.6%, Windscar Earring II 4.6%, Aeroguard Ring II 4.6%, Tempest Ring II 4.6%, Fury Bracelet II 4.6%, Windguard Earring II 4.6%, Aeroguard Ring III 3.1%, Charged Talisman III 3.1%, Thunderbolt Amulet III 3.1%, Aeroblast Charm III 3.1%, Windguard Earring III 3.1%, Windscar Earring III 3.1%, Chain Ring 3.1%, Fury Bracelet III 3.1%, Tempest Ring + 3.1%, Tempest Ring III 3.1%, Fury Bracelet + 3.1%, Fulminous Regalia 3.1%, Zeal Bracelet + 3.1%, Zeal Bracelet III 3.1%, Float Ring 3.1%, Electroshock Emblem 3.1% |
| `ac_Stre_r` | Life Brooch II 2.5%, Cryoblast Charm II 2.5%, Aeroblast Charm II 2.5%, Combustion Amulet II 2.5%, Icicle Amulet II 2.5%, Thunderbolt Amulet II 2.5%, Blazing Talisman II 2.5%, Glacial Talisman II 2.5%, Pyroblast Charm II 2.5%, Charged Talisman II 2.5%, Vigilant Corsage 2.5%, Scorched Clip 2.5%, Frozen Clip 2.5%, Cursed Clip 2.5%, Burning Barrette 2.5%, Freezing Barrette 2.5%, Breezy Barrette 2.5%, Serenity Bandage 2.5%, Windguard Earring II 2.5%, Frostguard Earring II 2.5%, Scaldguard Earring II 2.5%, Vigor Brooch II 2.5%, Durable Brooch II 2.5%, Mighty Bracelet II 2.5%, Fierce Bracelet II 2.5%, Critical Bracelet II 2.5%, Dire Bracelet II 2.5%, Zeal Bracelet II 2.5%, Fury Bracelet II 2.5%, Inferno Ring II 2.5%, Blizzard Ring II 2.5%, Tempest Ring II 2.5%, Igniguard Ring II 2.5%, Glaciguard Ring II 2.5%, Aeroguard Ring II 2.5%, Scalding Earring II 2.5%, Frostbite Earring II 2.5%, Windscar Earring II 2.5%, Scavenger's Coin 2.5%, Plucky Herb Pot 2.5% |
| `ac_Stre_sr` | Life Brooch III 1.5%, Windguard Earring III 1.5%, Pyroblast Charm III 1.5%, Cryoblast Charm III 1.5%, Aeroblast Charm III 1.5%, Combustion Amulet III 1.5%, Icicle Amulet III 1.5%, Thunderbolt Amulet III 1.5%, Blazing Talisman III 1.5%, Glacial Talisman III 1.5%, Charged Talisman III 1.5%, Resurrection Doll 1.5%, Resilient Corsage 1.5%, Vajra Corsage 1.5%, Dimensional Hourglass 1.5%, Wicked Stitches 1.5%, Resolute Lantern 1.5%, Sleepy Tiara 1.5%, Springy Anklet 1.5%, Swiftest Boots 1.5%, Dashing Scarf 1.5%, All-Seeing Compass 1.5%, Conflagrant Regalia 1.5%, Crystalline Regalia 1.5%, Fulminous Regalia 1.5%, Master Merchant's Turban 1.5%, Trusty Piggy Bank 1.5%, Meteorite Emblem 1.5%, Blizzard Emblem 1.5%, Electroshock Emblem 1.5%, Frostguard Earring III 1.5%, Scaldguard Earring III 1.5%, Windscar Earring III 1.5%, Frostbite Earring III 1.5%, Vigor Brooch III 1.5%, Durable Brooch III 1.5%, Mighty Bracelet III 1.5%, Mighty Bracelet + 1.5%, Fierce Bracelet III 1.5%, Fierce Bracelet + 1.5%, Critical Bracelet III 1.5%, Critical Bracelet + 1.5%, Dire Bracelet III 1.5%, Dire Bracelet + 1.5%, Zeal Bracelet III 1.5%, Zeal Bracelet + 1.5%, Fury Bracelet III 1.5%, Fury Bracelet + 1.5%, Treacherous Gloves 1.5%, Inferno Ring III 1.5%, Tenacity Ring 1.5%, Melee Ring 1.5%, Blizzard Ring III 1.5%, Blizzard Ring + 1.5%, Deadly Ring 1.5%, Hawkeye Ring 1.5%, Tempest Ring III 1.5%, Tempest Ring + 1.5%, Float Ring 1.5%, Chain Ring 1.5%, Igniguard Ring III 1.5%, Glaciguard Ring III 1.5%, Aeroguard Ring III 1.5%, Scalding Earring III 1.5%, Inferno Ring + 1.5%, Swift Combat Boots 1.5% |
| `ac_shp_dlc` | Conflagrant Regalia 10%, Crystalline Regalia 10%, Fulminous Regalia 10%, Master Merchant's Turban 10%, Trusty Piggy Bank 10%, Meteorite Emblem 10%, Blizzard Emblem 10%, Electroshock Emblem 10%, Treacherous Gloves 10%, Swift Combat Boots 10% |
| `ac_shp_br_01_01f` | Mighty Bracelet I 4%, Blazing Talisman III 4%, Blazing Talisman II 4%, Blazing Talisman I 4%, Combustion Amulet III 4%, Combustion Amulet II 4%, Combustion Amulet I 4%, Pyroblast Charm III 4%, Pyroblast Charm II 4%, Pyroblast Charm I 4%, Melee Ring 4%, Conflagrant Regalia 4%, Tenacity Ring 4%, Inferno Ring III 4%, Inferno Ring II 4%, Inferno Ring I 4%, Fierce Bracelet + 4%, Fierce Bracelet III 4%, Fierce Bracelet II 4%, Fierce Bracelet I 4%, Mighty Bracelet + 4%, Mighty Bracelet III 4%, Mighty Bracelet II 4%, Inferno Ring + 4%, Meteorite Emblem 4% |
| `ac_shp_br_01_01i` | Critical Bracelet I 4%, Glacial Talisman III 4%, Glacial Talisman II 4%, Glacial Talisman I 4%, Icicle Amulet III 4%, Icicle Amulet II 4%, Icicle Amulet I 4%, Cryoblast Charm III 4%, Cryoblast Charm II 4%, Cryoblast Charm I 4%, Hawkeye Ring 4%, Crystalline Regalia 4%, Deadly Ring 4%, Blizzard Ring III 4%, Blizzard Ring II 4%, Blizzard Ring I 4%, Dire Bracelet + 4%, Dire Bracelet III 4%, Dire Bracelet II 4%, Dire Bracelet I 4%, Critical Bracelet + 4%, Critical Bracelet III 4%, Critical Bracelet II 4%, Blizzard Ring + 4%, Blizzard Emblem 4% |
| `ac_shp_br_01_01w` | Zeal Bracelet I 4%, Charged Talisman III 4%, Charged Talisman II 4%, Charged Talisman I 4%, Thunderbolt Amulet III 4%, Thunderbolt Amulet II 4%, Thunderbolt Amulet I 4%, Aeroblast Charm III 4%, Aeroblast Charm II 4%, Aeroblast Charm I 4%, Chain Ring 4%, Fulminous Regalia 4%, Float Ring 4%, Tempest Ring III 4%, Tempest Ring II 4%, Tempest Ring I 4%, Fury Bracelet + 4%, Fury Bracelet III 4%, Fury Bracelet II 4%, Fury Bracelet I 4%, Zeal Bracelet + 4%, Zeal Bracelet III 4%, Zeal Bracelet II 4%, Tempest Ring + 4%, Electroshock Emblem 4% |
| `ac_shp_br_01_02` | Life Brooch I 2.8%, Glacial Talisman I 2.8%, Blazing Talisman I 2.8%, Thunderbolt Amulet I 2.8%, Icicle Amulet I 2.8%, Combustion Amulet I 2.8%, Aeroblast Charm I 2.8%, Cryoblast Charm I 2.8%, Pyroblast Charm I 2.8%, Tempest Ring I 2.8%, Charged Talisman I 2.8%, Inferno Ring I 2.8%, Blizzard Ring I 2.8%, Vigor Brooch I 2.8%, Durable Brooch I 2.8%, Mighty Bracelet I 2.8%, Charged Talisman II 2.8%, Critical Bracelet I 2.8%, Dire Bracelet I 2.8%, Zeal Bracelet I 2.8%, Fury Bracelet I 2.8%, Fierce Bracelet I 2.8%, Blazing Talisman II 1.9%, Thunderbolt Amulet II 1.9%, Icicle Amulet II 1.9%, Combustion Amulet II 1.9%, Aeroblast Charm II 1.9%, Cryoblast Charm II 1.9%, Pyroblast Charm II 1.9%, Tempest Ring II 1.9%, Blizzard Ring II 1.9%, Fury Bracelet II 1.9%, Zeal Bracelet II 1.9%, Dire Bracelet II 1.9%, Fierce Bracelet II 1.9%, Mighty Bracelet II 1.9%, Durable Brooch II 1.9%, Vigor Brooch II 1.9%, Life Brooch II 1.9%, Glacial Talisman II 1.9%, Inferno Ring II 1.9%, Critical Bracelet II 1.9% |
| `ac_shp_br_02_01` | Life Brooch I 1.6%, Charged Talisman I 1.6%, Glacial Talisman I 1.6%, Blazing Talisman I 1.6%, Thunderbolt Amulet I 1.6%, Icicle Amulet I 1.6%, Aeroblast Charm I 1.6%, Cryoblast Charm I 1.6%, Pyroblast Charm I 1.6%, Tempest Ring I 1.6%, Combustion Amulet I 1.6%, Inferno Ring I 1.6%, Blizzard Ring I 1.6%, Durable Brooch I 1.6%, Mighty Bracelet I 1.6%, Fierce Bracelet I 1.6%, Vigor Brooch I 1.6%, Dire Bracelet I 1.6%, Zeal Bracelet I 1.6%, Fury Bracelet I 1.6%, Critical Bracelet I 1.6%, Pyroblast Charm II 1.2%, Charged Talisman II 1.2%, Glacial Talisman II 1.2%, Blazing Talisman II 1.2%, Thunderbolt Amulet II 1.2%, Icicle Amulet II 1.2%, Combustion Amulet II 1.2%, Aeroblast Charm II 1.2%, Cryoblast Charm II 1.2%, Blizzard Ring II 1.2%, Tempest Ring II 1.2%, Fury Bracelet II 1.2%, Zeal Bracelet II 1.2%, Dire Bracelet II 1.2%, Critical Bracelet II 1.2%, Fierce Bracelet II 1.2%, Mighty Bracelet II 1.2%, Durable Brooch II 1.2%, Vigor Brooch II 1.2%, Life Brooch II 1.2%, Inferno Ring II 1.2%, Chain Ring 0.8%, Glacial Talisman III 0.8%, Blazing Talisman III 0.8%, Thunderbolt Amulet III 0.8%, Pyroblast Charm III 0.8%, Combustion Amulet III 0.8%, Aeroblast Charm III 0.8%, Cryoblast Charm III 0.8%, Charged Talisman III 0.8%, Icicle Amulet III 0.8%, Resurrection Doll 0.8%, Dashing Scarf 0.8%, Vajra Corsage 0.8%, Dimensional Hourglass 0.8%, Springy Anklet 0.8%, Swiftest Boots 0.8%, Conflagrant Regalia 0.8%, Crystalline Regalia 0.8%, Fulminous Regalia 0.8%, Master Merchant's Turban 0.8%, Meteorite Emblem 0.8%, Blizzard Emblem 0.8%, Resilient Corsage 0.8%, Float Ring 0.8%, Mighty Bracelet + 0.8%, Tempest Ring III 0.8%, Life Brooch III 0.8%, Vigor Brooch III 0.8%, Durable Brooch III 0.8%, Mighty Bracelet III 0.8%, Electroshock Emblem 0.8%, Fierce Bracelet III 0.8%, Fierce Bracelet + 0.8%, Critical Bracelet III 0.8%, Critical Bracelet + 0.8%, Dire Bracelet III 0.8%, Dire Bracelet + 0.8%, Zeal Bracelet III 0.8%, Zeal Bracelet + 0.8%, Fury Bracelet III 0.8%, Fury Bracelet + 0.8%, Inferno Ring III 0.8%, Inferno Ring + 0.8%, Tenacity Ring 0.8%, Melee Ring 0.8%, Blizzard Ring III 0.8%, Blizzard Ring + 0.8%, Deadly Ring 0.8%, Hawkeye Ring 0.8%, Tempest Ring + 0.8%, Swift Combat Boots 0.8% |
| `ac_shp_br_03_01` | Life Brooch II 1.8%, Charged Talisman II 1.8%, Glacial Talisman II 1.8%, Blazing Talisman II 1.8%, Thunderbolt Amulet II 1.8%, Icicle Amulet II 1.8%, Aeroblast Charm II 1.8%, Cryoblast Charm II 1.8%, Pyroblast Charm II 1.8%, Tempest Ring II 1.8%, Combustion Amulet II 1.8%, Inferno Ring II 1.8%, Fury Bracelet II 1.8%, Zeal Bracelet II 1.8%, Dire Bracelet II 1.8%, Critical Bracelet II 1.8%, Fierce Bracelet II 1.8%, Mighty Bracelet II 1.8%, Durable Brooch II 1.8%, Vigor Brooch II 1.8%, Blizzard Ring II 1.8%, Charged Talisman III 1.2%, Glacial Talisman III 1.2%, Blazing Talisman III 1.2%, Thunderbolt Amulet III 1.2%, Pyroblast Charm III 1.2%, Combustion Amulet III 1.2%, Aeroblast Charm III 1.2%, Cryoblast Charm III 1.2%, Resurrection Doll 1.2%, Icicle Amulet III 1.2%, Resilient Corsage 1.2%, Meteorite Emblem 1.2%, Dimensional Hourglass 1.2%, Springy Anklet 1.2%, Swiftest Boots 1.2%, Dashing Scarf 1.2%, Conflagrant Regalia 1.2%, Crystalline Regalia 1.2%, Fulminous Regalia 1.2%, Master Merchant's Turban 1.2%, Chain Ring 1.2%, Blizzard Emblem 1.2%, Vajra Corsage 1.2%, Float Ring 1.2%, Fury Bracelet + 1.2%, Tempest Ring III 1.2%, Life Brooch III 1.2%, Vigor Brooch III 1.2%, Durable Brooch III 1.2%, Mighty Bracelet III 1.2%, Mighty Bracelet + 1.2%, Fierce Bracelet III 1.2%, Fierce Bracelet + 1.2%, Critical Bracelet III 1.2%, Critical Bracelet + 1.2%, Dire Bracelet III 1.2%, Dire Bracelet + 1.2%, Zeal Bracelet III 1.2%, Zeal Bracelet + 1.2%, Fury Bracelet III 1.2%, Electroshock Emblem 1.2%, Inferno Ring III 1.2%, Inferno Ring + 1.2%, Tenacity Ring 1.2%, Melee Ring 1.2%, Blizzard Ring III 1.2%, Blizzard Ring + 1.2%, Deadly Ring 1.2%, Hawkeye Ring 1.2%, Tempest Ring + 1.2%, Swift Combat Boots 1.2% |
| `ac_shp_br_fix_31` | Pyroblast Charm I 100% |
| `ac_shp_br_fix_32` | Combustion Amulet I 100% |
| `ac_shp_br_fix_33` | Cryoblast Charm I 100% |
| `ac_shp_br_fix_34` | Icicle Amulet I 100% |
| `ac_shp_br_fix_35` | Aeroblast Charm I 100% |
| `ac_shp_br_fix_36` | Thunderbolt Amulet I 100% |
| `ac_shp_br_fix_51` | Mighty Bracelet II 100% |
| `ac_shp_br_fix_52` | Fierce Bracelet II 100% |
| `ac_shp_br_fix_53` | Critical Bracelet II 100% |
| `ac_shp_br_fix_54` | Dire Bracelet II 100% |
| `ac_shp_br_fix_55` | Zeal Bracelet II 100% |
| `ac_shp_br_fix_56` | Fury Bracelet II 100% |
| `ac_shp_br_fix_71` | Inferno Ring III 100% |
| `ac_shp_br_fix_72` | Tenacity Ring 100% |
| `ac_shp_br_fix_73` | Blizzard Ring III 100% |
| `ac_shp_br_fix_74` | Deadly Ring 100% |
| `ac_shp_br_fix_75` | Tempest Ring III 100% |
| `ac_shp_br_fix_76` | Float Ring 100% |
| `ac_tre_br_01` | Life Brooch I 1.9%, Charged Talisman I 1.9%, Glacial Talisman I 1.9%, Blazing Talisman I 1.9%, Thunderbolt Amulet I 1.9%, Icicle Amulet I 1.9%, Aeroblast Charm I 1.9%, Cryoblast Charm I 1.9%, Pyroblast Charm I 1.9%, Tempest Ring I 1.9%, Combustion Amulet I 1.9%, Inferno Ring I 1.9%, Blizzard Ring I 1.9%, Durable Brooch I 1.9%, Mighty Bracelet I 1.9%, Fierce Bracelet I 1.9%, Vigor Brooch I 1.9%, Dire Bracelet I 1.9%, Zeal Bracelet I 1.9%, Fury Bracelet I 1.9%, Critical Bracelet I 1.9%, Pyroblast Charm II 1.3%, Charged Talisman II 1.3%, Glacial Talisman II 1.3%, Blazing Talisman II 1.3%, Thunderbolt Amulet II 1.3%, Icicle Amulet II 1.3%, Combustion Amulet II 1.3%, Aeroblast Charm II 1.3%, Cryoblast Charm II 1.3%, Blizzard Ring II 1.3%, Tempest Ring II 1.3%, Fury Bracelet II 1.3%, Zeal Bracelet II 1.3%, Dire Bracelet II 1.3%, Critical Bracelet II 1.3%, Fierce Bracelet II 1.3%, Mighty Bracelet II 1.3%, Durable Brooch II 1.3%, Vigor Brooch II 1.3%, Life Brooch II 1.3%, Inferno Ring II 1.3%, Chain Ring 0.6%, Glacial Talisman III 0.6%, Blazing Talisman III 0.6%, Thunderbolt Amulet III 0.6%, Pyroblast Charm III 0.6%, Combustion Amulet III 0.6%, Aeroblast Charm III 0.6%, Cryoblast Charm III 0.6%, Charged Talisman III 0.6%, Icicle Amulet III 0.6%, Resurrection Doll 0.6%, Dashing Scarf 0.6%, Vajra Corsage 0.6%, Dimensional Hourglass 0.6%, Springy Anklet 0.6%, Swiftest Boots 0.6%, Conflagrant Regalia 0.6%, Crystalline Regalia 0.6%, Fulminous Regalia 0.6%, Master Merchant's Turban 0.6%, Meteorite Emblem 0.6%, Blizzard Emblem 0.6%, Resilient Corsage 0.6%, Float Ring 0.6%, Mighty Bracelet + 0.6%, Tempest Ring III 0.6%, Life Brooch III 0.6%, Vigor Brooch III 0.6%, Durable Brooch III 0.6%, Mighty Bracelet III 0.6%, Electroshock Emblem 0.6%, Fierce Bracelet III 0.6%, Fierce Bracelet + 0.6%, Critical Bracelet III 0.6%, Critical Bracelet + 0.6%, Dire Bracelet III 0.6%, Dire Bracelet + 0.6%, Zeal Bracelet III 0.6%, Zeal Bracelet + 0.6%, Fury Bracelet III 0.6%, Fury Bracelet + 0.6%, Inferno Ring III 0.6%, Inferno Ring + 0.6%, Tenacity Ring 0.6%, Melee Ring 0.6%, Blizzard Ring III 0.6%, Blizzard Ring + 0.6%, Deadly Ring 0.6%, Hawkeye Ring 0.6%, Tempest Ring + 0.6%, Swift Combat Boots 0.6% |

### Lilliput pools

| Pool | Lilliputs |
|---|---|
| `al_ent_01` | Ratty 100% |
| `al_ent_02` | Huey 100% |
| `al_ent_03` | Thump 100% |
| `al_ent` | Sling 100% |
| `al_01_r` | Ratty 6.5%, Huey 6.5%, Sling 6.5%, Cog 6.5%, Thump 6.5%, Sparrow 6.5%, Firehouse 3.2%, Buttons 3.2%, Victoria 3.2%, Makeway 3.2%, Trey 3.2%, Claire 3.2%, Drake 3.2%, Spike 3.2%, Peck 3.2%, Penguin Knight 3.2%, Maverick 3.2%, Doomflap 3.2%, Triptrap 3.2%, Sophie 1.6%, Lionel 1.6%, Angela 1.6%, Frost Dragon 1.6%, Chuck 1.6%, Buzz 1.6%, Heidi 1.6%, Waterwheel 1.6%, Felicity 1.6%, Flame Dragon 1.6%, Kunoichi 1.6%, Storm Dragon 1.6% |
| `al_02_r` | Ratty 4.6%, Huey 4.6%, Sling 4.6%, Cog 4.6%, Thump 4.6%, Sparrow 4.6%, Buttons 3.5%, Trey 3.5%, Penguin Knight 3.5%, Claire 3.5%, Triptrap 3.5%, Maverick 3.5%, Doomflap 3.5%, Spike 3.5%, Drake 3.5%, Peck 3.5%, Makeway 3.1%, Victoria 3.1%, Firehouse 3.1%, Flame Dragon 2.3%, Felicity 2.3%, Waterwheel 2.3%, Heidi 2.3%, Angela 2.3%, Sophie 2.3%, Kunoichi 2.3%, Lionel 2.3%, Frost Dragon 2.3%, Buzz 2.3%, Chuck 2.3%, Storm Dragon 2.3% |
| `al_03_r` | Ratty 3.2%, Flame Dragon 3.2%, Cog 3.2%, Felicity 3.2%, Waterwheel 3.2%, Heidi 3.2%, Firehouse 3.2%, Chuck 3.2%, Buttons 3.2%, Angela 3.2%, Victoria 3.2%, Sophie 3.2%, Kunoichi 3.2%, Lionel 3.2%, Frost Dragon 3.2%, Claire 3.2%, Thump 3.2%, Makeway 3.2%, Trey 3.2%, Penguin Knight 3.2%, Sparrow 3.2%, Drake 3.2%, Triptrap 3.2%, Maverick 3.2%, Doomflap 3.2%, Peck 3.2%, Spike 3.2%, Sling 3.2%, Huey 3.2%, Buzz 3.2%, Storm Dragon 3.2% |
| `al_01_sr` | Makeway 5.9%, Victoria 5.9%, Firehouse 5.9%, Quickshot 2.9%, Goddess Amelie 2.9%, Pirate King Kidd 2.9%, Halvor 2.9%, Ace 2.9%, Jack 2.9%, Queen 2.9%, King 2.9%, Reaper 2.9%, Tomoe 2.9%, Tristan 2.9%, Storm Dragon 2.9%, Frost Dragon 2.9%, Flame Dragon 2.9%, Bramwell 2.9%, Felicity 2.9%, Waterwheel 2.9%, Heidi 2.9%, Pierce 2.9%, Chuck 2.9%, Freya 2.9%, Angela 2.9%, Sophie 2.9%, Kunoichi 2.9%, Lionel 2.9%, Buzz 2.9%, Oceane 2.9%, Hanzo 2.9% |
| `al_02_sr` | Makeway 4.2%, Victoria 4.2%, Firehouse 4.2%, Quickshot 3.1%, Goddess Amelie 3.1%, Pirate King Kidd 3.1%, Halvor 3.1%, Ace 3.1%, Jack 3.1%, Queen 3.1%, King 3.1%, Reaper 3.1%, Tomoe 3.1%, Tristan 3.1%, Storm Dragon 3.1%, Frost Dragon 3.1%, Flame Dragon 3.1%, Bramwell 3.1%, Felicity 3.1%, Waterwheel 3.1%, Heidi 3.1%, Pierce 3.1%, Chuck 3.1%, Freya 3.1%, Angela 3.1%, Sophie 3.1%, Kunoichi 3.1%, Lionel 3.1%, Buzz 3.1%, Oceane 3.1%, Hanzo 3.1% |
| `al_03_sr` | Hanzo 3.8%, Bramwell 3.8%, Tristan 3.8%, Tomoe 3.8%, Reaper 3.8%, Pierce 3.8%, King 3.8%, Oceane 3.8%, Queen 3.8%, Jack 3.8%, Ace 3.8%, Halvor 3.8%, Pirate King Kidd 3.8%, Goddess Amelie 3.8%, Quickshot 3.8%, Freya 3.8%, Storm Dragon 2.6%, Flame Dragon 2.6%, Felicity 2.6%, Waterwheel 2.6%, Heidi 2.6%, Firehouse 2.6%, Chuck 2.6%, Angela 2.6%, Victoria 2.6%, Sophie 2.6%, Kunoichi 2.6%, Lionel 2.6%, Buzz 2.6%, Frost Dragon 2.6%, Makeway 2.6% |
| `al_01_alc` | Ratty 3.2%, Cog 3.2%, Claire 3.2%, Thump 3.2%, Penguin Knight 3.2%, Sparrow 3.2%, Drake 3.2%, Trey 3.2%, Maverick 3.2%, Doomflap 3.2%, Peck 3.2%, Spike 3.2%, Sling 3.2%, Huey 3.2%, Triptrap 3.2%, Buttons 3.2%, Firehouse 2.1%, Storm Dragon 2.1%, Frost Dragon 2.1%, Flame Dragon 2.1%, Felicity 2.1%, Waterwheel 2.1%, Heidi 2.1%, Chuck 2.1%, Angela 2.1%, Victoria 2.1%, Sophie 2.1%, Kunoichi 2.1%, Lionel 2.1%, Buzz 2.1%, Makeway 2.1%, Freya 1.1%, Quickshot 1.1%, Goddess Amelie 1.1%, Pirate King Kidd 1.1%, Halvor 1.1%, Ace 1.1%, Jack 1.1%, Tomoe 1.1%, King 1.1%, Reaper 1.1%, Oceane 1.1%, Tristan 1.1%, Bramwell 1.1%, Pierce 1.1%, Queen 1.1%, Hanzo 1.1% |
| `al_01_shp` | Makeway 4.3%, Storm Dragon 4.3%, Frost Dragon 4.3%, Felicity 4.3%, Waterwheel 4.3%, Heidi 4.3%, Firehouse 4.3%, Chuck 4.3%, Flame Dragon 4.3%, Angela 4.3%, Victoria 4.3%, Sophie 4.3%, Kunoichi 4.3%, Lionel 4.3%, Buzz 4.3%, Quickshot 2.2%, Goddess Amelie 2.2%, Pirate King Kidd 2.2%, Halvor 2.2%, Ace 2.2%, Jack 2.2%, Queen 2.2%, Tomoe 2.2%, Reaper 2.2%, Freya 2.2%, Tristan 2.2%, Oceane 2.2%, Bramwell 2.2%, Pierce 2.2%, King 2.2%, Hanzo 2.2% |
| `al_test_new` | King 25%, Queen 25%, Jack 25%, Victoria 25% |
| `al_fire_def` | Spike 11%, Doomflap 11%, Maverick 11%, Drake 11%, Buzz 7.9%, Lionel 7.9%, Felicity 7.9%, Flame Dragon 7.9%, Tristan 5.3%, Tomoe 5.3%, King 5.3%, Halvor 5.3%, Quickshot 5.3% |
| `al_fire_cha` | Buzz 14%, Lionel 14%, Felicity 14%, Flame Dragon 14%, Tristan 9.1%, Tomoe 9.1%, King 9.1%, Halvor 9.1%, Quickshot 9.1% |
| `al_ice_def` | Triptrap 12%, Penguin Knight 12%, Trey 12%, Kunoichi 8.8%, Sophie 8.8%, Waterwheel 8.8%, Frost Dragon 8.8%, Freya 5.9%, Reaper 5.9%, Queen 5.9%, Pirate King Kidd 5.9%, Oceane 5.9% |
| `al_ice_cha` | Kunoichi 14%, Sophie 14%, Waterwheel 14%, Frost Dragon 14%, Freya 9.1%, Reaper 9.1%, Queen 9.1%, Pirate King Kidd 9.1%, Oceane 9.1% |
| `al_wind_def` | Peck 12%, Claire 12%, Buttons 12%, Angela 8.8%, Chuck 8.8%, Heidi 8.8%, Storm Dragon 8.8%, Pierce 5.9%, Bramwell 5.9%, Jack 5.9%, Goddess Amelie 5.9%, Hanzo 5.9% |
| `al_wind_cha` | Angela 14%, Chuck 14%, Heidi 14%, Storm Dragon 14%, Pierce 9.1%, Bramwell 9.1%, Jack 9.1%, Goddess Amelie 9.1%, Hanzo 9.1% |
| `al_Stre_r` | Makeway 6.7%, Buzz 6.7%, Lionel 6.7%, Kunoichi 6.7%, Sophie 6.7%, Victoria 6.7%, Angela 6.7%, Chuck 6.7%, Firehouse 6.7%, Heidi 6.7%, Waterwheel 6.7%, Felicity 6.7%, Flame Dragon 6.7%, Frost Dragon 6.7%, Storm Dragon 6.7% |
| `al_Stre_sr` | Freya 6.3%, Pierce 6.3%, Bramwell 6.3%, Tristan 6.3%, Tomoe 6.3%, Reaper 6.3%, King 6.3%, Queen 6.3%, Jack 6.3%, Ace 6.3%, Halvor 6.3%, Pirate King Kidd 6.3%, Goddess Amelie 6.3%, Quickshot 6.3%, Oceane 6.3%, Hanzo 6.3% |
| `al_shp_dlc` | Halvor 17%, Pirate King Kidd 17%, Goddess Amelie 17%, Quickshot 17%, Oceane 17%, Hanzo 17% |
| `al_shp_br_01_01f` | Spike 7.1%, Doomflap 7.1%, Maverick 7.1%, Drake 7.1%, Buzz 7.1%, Lionel 7.1%, Felicity 7.1%, Flame Dragon 7.1%, Tristan 7.1%, Tomoe 7.1%, King 7.1%, Halvor 7.1%, Quickshot 7.1%, Quickshot 7.1% |
| `al_shp_br_01_01i` | Triptrap 7.7%, Penguin Knight 7.7%, Trey 7.7%, Kunoichi 7.7%, Sophie 7.7%, Freya 7.7%, Waterwheel 7.7%, Frost Dragon 7.7%, Reaper 7.7%, Queen 7.7%, Pirate King Kidd 7.7%, Oceane 7.7%, Oceane 7.7% |
| `al_shp_br_01_01w` | Peck 7.7%, Claire 7.7%, Angela 7.7%, Buttons 7.7%, Chuck 7.7%, Pierce 7.7%, Heidi 7.7%, Bramwell 7.7%, Storm Dragon 7.7%, Jack 7.7%, Goddess Amelie 7.7%, Hanzo 7.7%, Hanzo 7.7% |
| `al_shp_br_01_02` | Ratty 3.8%, Buttons 3.8%, Claire 3.8%, Thump 3.8%, Trey 3.8%, Penguin Knight 3.8%, Sparrow 3.8%, Drake 3.8%, Cog 3.8%, Maverick 3.8%, Doomflap 3.8%, Peck 3.8%, Spike 3.8%, Sling 3.8%, Huey 3.8%, Triptrap 3.8%, Flame Dragon 2.6%, Felicity 2.6%, Waterwheel 2.6%, Heidi 2.6%, Firehouse 2.6%, Chuck 2.6%, Kunoichi 2.6%, Victoria 2.6%, Sophie 2.6%, Lionel 2.6%, Buzz 2.6%, Makeway 2.6%, Frost Dragon 2.6%, Angela 2.6%, Storm Dragon 2.6% |
| `al_shp_br_02_01` | Ratty 2.7%, Cog 2.7%, Buttons 2.7%, Claire 2.7%, Thump 2.7%, Penguin Knight 2.7%, Sparrow 2.7%, Drake 2.7%, Trey 2.7%, Maverick 2.7%, Doomflap 2.7%, Peck 2.7%, Spike 2.7%, Sling 2.7%, Huey 2.7%, Triptrap 2.7%, Heidi 2%, Storm Dragon 2%, Frost Dragon 2%, Flame Dragon 2%, Felicity 2%, Waterwheel 2%, Chuck 2%, Firehouse 2%, Victoria 2%, Sophie 2%, Kunoichi 2%, Lionel 2%, Buzz 2%, Makeway 2%, Angela 2%, Oceane 1.4%, Quickshot 1.4%, Hanzo 1.4%, Oceane 1.4%, Quickshot 1.4%, Goddess Amelie 1.4%, Pirate King Kidd 1.4%, Halvor 1.4%, Ace 1.4%, Reaper 1.4%, Queen 1.4%, King 1.4%, Tomoe 1.4%, Tristan 1.4%, Bramwell 1.4%, Pierce 1.4%, Freya 1.4%, Jack 1.4%, Hanzo 1.4% |
| `al_shp_br_03_01` | Makeway 3.6%, Storm Dragon 3.6%, Frost Dragon 3.6%, Flame Dragon 3.6%, Waterwheel 3.6%, Heidi 3.6%, Firehouse 3.6%, Felicity 3.6%, Angela 3.6%, Victoria 3.6%, Sophie 3.6%, Kunoichi 3.6%, Lionel 3.6%, Buzz 3.6%, Chuck 3.6%, Halvor 2.4%, Quickshot 2.4%, Hanzo 2.4%, Oceane 2.4%, Quickshot 2.4%, Goddess Amelie 2.4%, Pirate King Kidd 2.4%, Ace 2.4%, Pierce 2.4%, Queen 2.4%, King 2.4%, Reaper 2.4%, Tomoe 2.4%, Tristan 2.4%, Bramwell 2.4%, Oceane 2.4%, Freya 2.4%, Jack 2.4%, Hanzo 2.4% |
| `al_shp_br_fix_11` | Spike 100% |
| `al_shp_br_fix_12` | Drake 100% |
| `al_shp_br_fix_13` | Triptrap 100% |
| `al_shp_br_fix_14` | Penguin Knight 100% |
| `al_shp_br_fix_15` | Claire 100% |
| `al_shp_br_fix_16` | Buttons 100% |
| `al_shp_br_fix_21` | Doomflap 100% |
| `al_shp_br_fix_22` | Flame Dragon 100% |
| `al_shp_br_fix_23` | Trey 100% |
| `al_shp_br_fix_24` | Frost Dragon 100% |
| `al_shp_br_fix_25` | Peck 100% |
| `al_shp_br_fix_26` | Storm Dragon 100% |
| `al_shp_br_fix_41` | Lionel 100% |
| `al_shp_br_fix_42` | Felicity 100% |
| `al_shp_br_fix_43` | Sophie 100% |
| `al_shp_br_fix_44` | Waterwheel 100% |
| `al_shp_br_fix_45` | Chuck 100% |
| `al_shp_br_fix_46` | Heidi 100% |
| `al_shp_br_fix_61` | Tristan 100% |
| `al_shp_br_fix_62` | Tomoe 100% |
| `al_shp_br_fix_63` | Freya 100% |
| `al_shp_br_fix_64` | Reaper 100% |
| `al_shp_br_fix_65` | Pierce 100% |
| `al_shp_br_fix_66` | Bramwell 100% |
| `al_zip_01` | Ratty 6.3%, Huey 6.3%, Sling 6.3%, Spike 6.3%, Peck 6.3%, Doomflap 6.3%, Maverick 6.3%, Triptrap 6.3%, Drake 6.3%, Sparrow 6.3%, Penguin Knight 6.3%, Trey 6.3%, Thump 6.3%, Claire 6.3%, Buttons 6.3%, Cog 6.3% |
| `al_zip_02` | Makeway 6.7%, Buzz 6.7%, Lionel 6.7%, Kunoichi 6.7%, Sophie 6.7%, Victoria 6.7%, Angela 6.7%, Chuck 6.7%, Firehouse 6.7%, Heidi 6.7%, Waterwheel 6.7%, Felicity 6.7%, Flame Dragon 6.7%, Frost Dragon 6.7%, Storm Dragon 6.7% |
| `al_zip_03` | Freya 6.3%, Pierce 6.3%, Bramwell 6.3%, Tristan 6.3%, Tomoe 6.3%, Reaper 6.3%, King 6.3%, Queen 6.3%, Jack 6.3%, Ace 6.3%, Halvor 6.3%, Pirate King Kidd 6.3%, Goddess Amelie 6.3%, Quickshot 6.3%, Oceane 6.3%, Hanzo 6.3% |
| `al_tutorial_01` | Ratty 100% |
| `al_tutorial_02` | Huey 100% |

### Enemy gold and drops

Gold dropped when the enemy dies, and its drop table. Each drop-table entry has its own chance; they are not shares of 100%.

| Enemy | ID | Gold | Drop table |
|---|---|---:|---|
| Angela | `ChrAng0_E` | 20 | `lot_drp_02_r` |
| Angela | `ChrAng0_MH` | 20 | `lot_drp_02_r` |
| Sparrow | `ChrArc0_E` | 10 | `lot_drp_02_n` |
| Sparrow | `ChrArc0_MH` | 10 | `lot_drp_02_n` |
| Makeway | `ChrBlc0_E` | 30 | `lot_drp_01_sr` |
| Makeway | `ChrBlc0_MH` | 30 | `lot_drp_01_sr` |
| Buzz | `ChrBma0_E` | 10 | `lot_drp_01_n` |
| Buzz | `ChrBma0_MH` | 10 | `lot_drp_01_n` |
| Titan | `ChrBos0` | 500 | - |
| Fang (Fire) | `ChrBos1` | 500 | - |
| Titan (Hammer) | `ChrBos3` | 500 | - |
| Titan (Glaive) | `ChrBos4` | 500 | - |
| Fang (Wind) | `ChrBos5` | 500 | - |
| Fang (Ice) | `ChrBos6` | 500 | - |
| Spike | `ChrBrw0_E` | 30 | `lot_drp_01_sr` |
| Spike | `ChrBrw0_MH` | 30 | `lot_drp_01_sr` |
| Firehouse | `ChrChu0_E` | 30 | `lot_drp_01_sr` |
| Firehouse | `ChrChu0_MH` | 30 | `lot_drp_01_sr` |
| Claire | `ChrCle0_E` | 20 | `lot_drp_02_r` |
| Claire | `ChrCle0_MH` | 20 | `lot_drp_02_r` |
| Tristan | `ChrCsr0_E` | 30 | `lot_drp_03_sr` |
| Tristan | `ChrCsr0_GR` | 0 | `lot_drp_gry` |
| Tristan | `ChrCsr0_MH` | 30 | `lot_drp_03_sr` |
| Flame Dragon | `ChrDgn0_E` | 10 | `lot_drp_02_n` |
| Flame Dragon | `ChrDgn0_MH` | 10 | `lot_drp_02_n` |
| Frost Dragon | `ChrDgn2_E` | 10 | `lot_drp_03_n` |
| Frost Dragon | `ChrDgn2_MH` | 10 | `lot_drp_03_n` |
| Storm Dragon | `ChrDgn4_E` | 10 | `lot_drp_02_n` |
| Storm Dragon | `ChrDgn4_MH` | 10 | `lot_drp_02_n` |
| Bramwell | `ChrDno0_E` | 30 | `lot_drp_03_sr` |
| Bramwell | `ChrDno0_MH` | 30 | `lot_drp_03_sr` |
| Drake | `ChrDra0_E` | 30 | `lot_drp_02_sr` |
| Drake | `ChrDra0_MH` | 30 | `lot_drp_02_sr` |
| Witch Champions | `ChrEne0_BR` | 10 | `lot_drp_01_n` |
| Felicity | `ChrFry0_E` | 30 | `lot_drp_03_sr` |
| Felicity | `ChrFry0_GR` | 0 | `lot_drp_gry` |
| Felicity | `ChrFry0_MH` | 30 | `lot_drp_03_sr` |
| Doomflap | `ChrGag0_E` | 10 | `lot_drp_01_n` |
| Doomflap | `ChrGag0_MH` | 10 | `lot_drp_01_n` |
| Freya | `ChrHld0_E` | 30 | `lot_drp_03_sr` |
| Freya | `ChrHld0_GR` | 0 | `lot_drp_gry` |
| Freya | `ChrHld0_MH` | 30 | `lot_drp_03_sr` |
| Heidi | `ChrHpy0_E` | 20 | `lot_drp_03_r` |
| Heidi | `ChrHpy0_MH` | 20 | `lot_drp_03_r` |
| Kunoichi | `ChrHtm0_E` | 20 | `lot_drp_02_r` |
| Kunoichi | `ChrHtm0_MH` | 20 | `lot_drp_02_r` |
| Thump | `ChrJan0_E` | 30 | `lot_drp_02_sr` |
| Thump | `ChrJan0_MH` | 30 | `lot_drp_02_sr` |
| Jack | `ChrJck0_E_1` | 200 | - |
| Jack | `ChrJck0_E_2` | 200 | - |
| Jack | `ChrJck0_E_3` | 200 | - |
| Chuck | `ChrKib0_E` | 20 | `lot_drp_03_r` |
| Chuck | `ChrKib0_MH` | 20 | `lot_drp_03_r` |
| Buttons | `ChrKma0_E` | 20 | `lot_drp_02_r` |
| Buttons | `ChrKma0_MH` | 20 | `lot_drp_02_r` |
| King | `ChrKng0_H_1` | 200 | - |
| King | `ChrKng0_H_2` | 200 | - |
| King | `ChrKng0_H_3` | 200 | - |
| Lionel | `ChrLio0_E` | 10 | `lot_drp_03_n` |
| Lionel | `ChrLio0_MH` | 10 | `lot_drp_03_n` |
| Cog | `ChrLtn0_E` | 30 | `lot_drp_01_sr` |
| Cog | `ChrLtn0_MH` | 30 | `lot_drp_01_sr` |
| Huey | `ChrLut0_E` | 10 | `lot_drp_02_n` |
| Huey | `ChrLut0_MH` | 10 | `lot_drp_02_n` |
| Victoria | `ChrMal0_E` | 20 | `lot_drp_03_r` |
| Victoria | `ChrMal0_MH` | 20 | `lot_drp_03_r` |
| Maverick | `ChrMsl0_E` | 10 | `lot_drp_01_n` |
| Maverick | `ChrMsl0_MH` | 10 | `lot_drp_01_n` |
| Reaper | `ChrPlt0_E` | 30 | `lot_drp_03_sr` |
| Reaper | `ChrPlt0_GR` | 0 | `lot_drp_gry` |
| Reaper | `ChrPlt0_MH` | 30 | `lot_drp_03_sr` |
| Penguin Knight | `ChrPng0_E` | 20 | `lot_drp_02_r` |
| Penguin Knight | `ChrPng0_MH` | 20 | `lot_drp_02_r` |
| Queen | `ChrQen0_E_1` | 200 | - |
| Queen | `ChrQen0_E_2` | 200 | - |
| Queen | `ChrQen0_E_3` | 200 | - |
| Ratty | `ChrRat0_E` | 10 | `lot_drp_01_n` |
| Ratty | `ChrRat0_E_L` | 20 | `lot_drp_01_r` |
| Ratty | `ChrRat0_MH` | 10 | `lot_drp_01_n` |
| Ratty | `ChrRat0_MH_L` | 20 | `lot_drp_01_r` |
| Pierce | `ChrRon0_E` | 20 | `lot_drp_03_r` |
| Pierce | `ChrRon0_MH` | 20 | `lot_drp_03_r` |
| Sling | `ChrSlg0_E` | 10 | `lot_drp_01_n` |
| Sling | `ChrSlg0_MH` | 10 | `lot_drp_01_n` |
|  | `ChrThi0_E_01` | 300 | - |
|  | `ChrThi0_E_02` | 400 | - |
|  | `ChrThi0_E_03` | 500 | - |
| Tomoe | `ChrTme0_E` | 30 | `lot_drp_03_sr` |
| Tomoe | `ChrTme0_MH` | 30 | `lot_drp_03_sr` |
| Trey | `ChrTrc0_E` | 20 | `lot_drp_01_r` |
| Trey | `ChrTrc0_MH` | 20 | `lot_drp_01_r` |
| Triptrap | `ChrTrp0_E` | 10 | `lot_drp_01_n` |
| Triptrap | `ChrTrp0_MH` | 10 | `lot_drp_01_n` |
| Peck | `ChrVgl0_E` | 20 | `lot_drp_01_r` |
| Peck | `ChrVgl0_E_L` | 30 | `lot_drp_01_sr` |
| Peck | `ChrVgl0_MH` | 20 | `lot_drp_01_r` |
| Peck | `ChrVgl0_MH_L` | 30 | `lot_drp_01_sr` |
| Sophie | `ChrWin0_E` | 20 | `lot_drp_02_r` |
| Sophie | `ChrWin0_MH` | 20 | `lot_drp_02_r` |
| Waterwheel | `ChrWty0_E` | 20 | `lot_drp_03_r` |
| Waterwheel | `ChrWty0_MH` | 20 | `lot_drp_03_r` |

#### Drop tables

| Table | Drops |
|---|---|
| `default` | 10 gold 100% |
| `lot_des_01` | Herb 7%, Superior Herb 3%, Ruins Key 5%, 10 gold 100% |
| `lot_des_02` | Superior Herb 10%, Ruins Key 5%, 10 gold 100% |
| `lot_des_03` | Superior Herb 7%, Excellent Herb 3%, Ruins Key 5%, 10 gold 100% |
| `lot_des_hl_01` | Ruins Key 5%, 10 gold 100% |
| `lot_des_hl_02` | Ruins Key 5%, 10 gold 100% |
| `lot_des_hl_03` | Ruins Key 5%, 10 gold 100% |
| `lot_drp_01_n` | Tiny Gift 8%, Gift 4% |
| `lot_drp_01_r` | Gift 8%, Nice Gift 4% |
| `lot_drp_01_sr` | Gift 8%, Nice Gift 4%, Excellent Gift 2% |
| `lot_drp_02_n` | Tiny Gift 8%, Gift 4%, Nice Gift 2% |
| `lot_drp_02_r` | Gift 8%, Nice Gift 4%, Excellent Gift 2% |
| `lot_drp_02_sr` | Gift 8%, Nice Gift 4%, Excellent Gift 2%, Perfect Gift 2% |
| `lot_drp_03_n` | Tiny Gift 4%, Gift 6%, Nice Gift 4% |
| `lot_drp_03_r` | Gift 4%, Nice Gift 6%, Excellent Gift 4% |
| `lot_drp_03_sr` | Gift 4%, Nice Gift 6%, Excellent Gift 3%, Perfect Gift 3% |
| `lot_drp_gry` | Superior Herb 100% |

#### Breakable objects

| Object | Drop table |
|---|---|
| `ChrBrp0` | `default`, `lot_des_01`, `lot_des_hl_01` |
| `ChrBrp1` | `lot_des_02`, `lot_des_03`, `lot_des_hl_02`, `lot_des_hl_03` |
| `ChrBrp2` | `lot_des_03`, `lot_des_hl_03` |

### Town

#### Gold Cocco income

| Gold | Needs |
|---:|---|
| 1500 | perk Gold Cocco Boost II |
| 1000 | perk Gold Cocco Boost I |
| 500 | nothing (base) |

#### Globlet alchemy

| Needs | Result |
|---|---|
| perk Globlet Boost II | accessory from pool `ac_glowpot_03` 100% |
| perk Globlet Boost I | accessory from pool `ac_glowpot_02` 100% |
| nothing (base) | accessory from pool `ac_glowpot_01` 100% |

Cost of the Nth alchemy (all but the first need the game cleared):

| N | Cost |
|---:|---:|
| 1 | 0 |
| 2 | 500 |
| 3 | 1000 |
| 4 | 2000 |
| 5 | 4000 |
| 6 | 8000 |
| 7 | 15000 |
| 8 | 30000 |
| 9 | 60000 |
| 10 | 100000 |

#### Starting supplies

Supplies given at the start of a run, by rank. "Needs" is the `Val` threshold in the data.

| Rank | Needs | Gives |
|---:|---:|---|
| 0 | 0 | - |
| 1 | 200 | 100 gold 100% |
| 2 | 900 | 200 gold 100% + Lilliput from pool `al_01_r` 100% |
| 3 | 2000 | 300 gold 100% + Lilliput from pool `al_01_r` 100% + accessory from pool `ac_01_r` 100% |
| 4 | 4000 | 400 gold 100% + Lilliput from pool `al_01_r` 100% + Lilliput from pool `al_01_sr` 100% + accessory from pool `ac_01_r` 100% |
| 5 | 6000 | 500 gold 100% + Lilliput from pool `al_01_r` 100% + Lilliput from pool `al_01_sr` 100% + accessory from pool `ac_01_r` 100% + accessory from pool `ac_01_sr` 100% |

#### Affection reward pool

Accessory list in `TownDearnessItemData`, most likely the rewards for raising affection.

Life Brooch II 1.4%, Cryoblast Charm II 1.4%, Aeroblast Charm II 1.4%, Combustion Amulet II 1.4%, Icicle Amulet II 1.4%, Thunderbolt Amulet II 1.4%, Blazing Talisman II 1.4%, Glacial Talisman II 1.4%, Charged Talisman II 1.4%, Serenity Bandage 1.4%, Vigilant Corsage 1.4%, Scorched Clip 1.4%, Frozen Clip 1.4%, Cursed Clip 1.4%, Freezing Barrette 1.4%, Breezy Barrette 1.4%, Scavenger's Coin 1.4%, Plucky Herb Pot 1.4%, Pyroblast Charm II 1.4%, Windguard Earring II 1.4%, Burning Barrette 1.4%, Scaldguard Earring II 1.4%, Frostguard Earring II 1.4%, Vigor Brooch II 1.4%, Durable Brooch II 1.4%, Fierce Bracelet II 1.4%, Critical Bracelet II 1.4%, Dire Bracelet II 1.4%, Zeal Bracelet II 1.4%, Fury Bracelet II 1.4%, Mighty Bracelet II 1.4%, Blizzard Ring II 1.4%, Tempest Ring II 1.4%, Igniguard Ring II 1.4%, Glaciguard Ring II 1.4%, Aeroguard Ring II 1.4%, Scalding Earring II 1.4%, Frostbite Earring II 1.4%, Inferno Ring II 1.4%, Windscar Earring II 1.4%, Resilient Corsage 0.7%, Resurrection Doll 0.7%, Charged Talisman III 0.7%, Glacial Talisman III 0.7%, Blazing Talisman III 0.7%, Thunderbolt Amulet III 0.7%, Cryoblast Charm III 0.7%, Combustion Amulet III 0.7%, Aeroblast Charm III 0.7%, Pyroblast Charm III 0.7%, Windguard Earring III 0.7%, Vajra Corsage 0.7%, Frostguard Earring III 0.7%, Icicle Amulet III 0.7%, Dimensional Hourglass 0.7%, Crystalline Regalia 0.7%, Resolute Lantern 0.7%, Sleepy Tiara 0.7%, Springy Anklet 0.7%, Swiftest Boots 0.7%, Dashing Scarf 0.7%, All-Seeing Compass 0.7%, Conflagrant Regalia 0.7%, Fulminous Regalia 0.7%, Master Merchant's Turban 0.7%, Trusty Piggy Bank 0.7%, Meteorite Emblem 0.7%, Blizzard Emblem 0.7%, Electroshock Emblem 0.7%, Scaldguard Earring III 0.7%, Wicked Stitches 0.7%, Windscar Earring III 0.7%, Zeal Bracelet + 0.7%, Scalding Earring III 0.7%, Life Brooch III 0.7%, Vigor Brooch III 0.7%, Durable Brooch III 0.7%, Mighty Bracelet III 0.7%, Mighty Bracelet + 0.7%, Fierce Bracelet III 0.7%, Fierce Bracelet + 0.7%, Critical Bracelet III 0.7%, Critical Bracelet + 0.7%, Dire Bracelet III 0.7%, Dire Bracelet + 0.7%, Zeal Bracelet III 0.7%, Treacherous Gloves 0.7%, Fury Bracelet III 0.7%, Frostbite Earring III 0.7%, Fury Bracelet + 0.7%, Inferno Ring + 0.7%, Tenacity Ring 0.7%, Melee Ring 0.7%, Blizzard Ring III 0.7%, Blizzard Ring + 0.7%, Deadly Ring 0.7%, Hawkeye Ring 0.7%, Tempest Ring III 0.7%, Tempest Ring + 0.7%, Float Ring 0.7%, Chain Ring 0.7%, Igniguard Ring III 0.7%, Glaciguard Ring III 0.7%, Aeroguard Ring III 0.7%, Inferno Ring III 0.7%, Swift Combat Boots 0.7%

### Boss Rush

Starting gold and Lilliputs per Boss Rush course:

| Course | Gold | Lilliputs |
|---|---:|---|
| `d_boss01` | 2000 | Ratty, Huey, Thump |
| `d_boss02` | 2000 | Ratty, Huey, Thump |
| `d_boss03` | 2000 | Ratty, Huey, Thump |
| `d_boss04` | 2000 | Ratty, Huey, Thump |
| `d_boss05` | 2000 | Ratty, Huey, Thump |
| `d_boss11` | 2000 | Ratty, Huey, Thump |

Mission rewards. Each mission has four goal types (0 to 3) with three ranks each, written as `threshold:reward`. The data does not name the goal types; -1 seems to mean "always".

| Mission | Type 0 | Type 1 | Type 2 | Type 3 |
|---|---|---|---|---|
| `brm_01_01` | -1:250, 60:500, 30:750 | 0:250, 750:500, 1500:750 | -1:250, 100:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_01_02` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 100:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_01_03` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 100:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_02_01` | -1:250, 60:500, 30:750 | 0:250, 750:500, 1500:750 | -1:250, 100:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_02_02` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 100:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_02_03` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 150:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_03_01` | -1:250, 120:500, 60:750 | 0:250, 750:500, 1500:750 | -1:250, 150:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_03_02` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 150:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_03_03` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 200:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_04_01` | -1:250, 90:500, 60:750 | 0:250, 750:500, 1500:750 | -1:250, 150:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_04_02` | -1:250, 90:500, 60:750 | 0:250, 1000:500, 2000:750 | -1:250, 150:500, 1:750 | 0:250, 20:500, 40:750 |
| `brm_04_03` | -1:250, 135:500, 90:750 | 0:250, 1500:500, 3000:750 | -1:250, 150:500, 1:750 | 0:250, 30:500, 60:750 |
| `brm_04_04` | -1:250, 135:500, 90:750 | 0:250, 2000:500, 4000:750 | -1:250, 150:500, 1:750 | 0:250, 40:500, 80:750 |
| `brm_05_01` | -1:250, 90:500, 60:750 | 0:250, 750:500, 1500:750 | -1:250, 150:500, 1:750 | 0:250, 15:500, 30:750 |
| `brm_05_02` | -1:250, 135:500, 90:750 | 0:250, 1000:500, 2000:750 | -1:250, 150:500, 1:750 | 0:250, 20:500, 40:750 |
| `brm_05_03` | -1:250, 90:500, 60:750 | 0:250, 1500:500, 3000:750 | -1:250, 150:500, 1:750 | 0:250, 20:500, 40:750 |
| `brm_05_04` | -1:250, 135:500, 90:750 | 0:250, 2000:500, 4000:750 | -1:250, 200:500, 1:750 | 0:250, 30:500, 60:750 |
| `brm_05_05` | -1:250, 90:500, 60:750 | 0:250, 2000:500, 4000:750 | -1:250, 200:500, 1:750 | 0:250, 40:500, 80:750 |
| `brm_05_06` | -1:250, 225:500, 150:750 | 0:250, 2500:500, 5000:750 | -1:250, 300:500, 1:750 | 0:250, 30:500, 60:750 |
| `brm_05_07` | -1:250, 270:500, 180:750 | 0:250, 2500:500, 5000:750 | -1:250, 300:500, 1:750 | 0:250, 50:500, 100:750 |
| `brm_11_01` | -1:100, 90:250, 60:500 | 0:100, 300:250, 600:500 | -1:100, 100:250, 1:500 | 0:100, 25:250, 50:500 |
| `brm_11_02` | -1:100, 135:250, 90:500 | 0:100, 350:250, 700:500 | -1:100, 100:250, 1:500 | 0:100, 30:250, 60:500 |
| `brm_11_03` | -1:100, 90:250, 60:500 | 0:100, 400:250, 800:500 | -1:100, 100:250, 1:500 | 0:100, 25:250, 50:500 |
| `brm_11_04` | -1:100, 135:250, 90:500 | 0:100, 500:250, 1000:500 | -1:100, 100:250, 1:500 | 0:100, 30:250, 60:500 |
| `brm_11_05` | -1:100, 90:250, 60:500 | 0:100, 600:250, 1200:500 | -1:100, 100:250, 1:500 | 0:100, 30:250, 60:500 |
| `brm_11_06` | -1:100, 225:250, 150:500 | 0:100, 700:250, 1400:500 | -1:100, 150:250, 1:500 | 0:100, 30:250, 60:500 |
| `brm_11_07` | -1:100, 270:250, 180:500 | 0:100, 1000:250, 2000:500 | -1:100, 150:250, 1:500 | 0:100, 40:250, 80:500 |

### Barrel challenge rewards

Barrel challenge rooms give a chest based on your score: the highest threshold you reach picks the chest.

| Reward set | Score : loot table |
|---|---|
| `rwd_01_obj_01` | 40+ : `tbl_01_obj_big`, 25+ : `tbl_01_sr`, 15+ : `tbl_01_r`, 0+ : `tbl_01_n` |
| `rwd_02_obj_01` | 40+ : `tbl_02_obj_big`, 25+ : `tbl_02_sr`, 15+ : `tbl_02_r`, 0+ : `tbl_02_n` |
| `rwd_03_obj_01` | 40+ : `tbl_03_obj_big`, 25+ : `tbl_03_sr`, 15+ : `tbl_03_r`, 0+ : `tbl_03_n` |

