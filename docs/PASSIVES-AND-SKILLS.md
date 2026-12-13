# Little Noah: passives, perks, items and skills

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

