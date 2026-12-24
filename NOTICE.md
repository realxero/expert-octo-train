# Credits and licences

Leonida First Responder is distributed under the GNU General Public License v3.0 (see LICENSE).

It is a rewrite of [realxero/Leonida-First-Responder](https://github.com/realxero/Leonida-First-Responder), which is a modified version of [Leonida Dispatch](https://github.com/Fritix8477/leonida-dispatch) v1.1.12-fr.3.38 by Fritix, itself a modified version of Leonida Patrol by Zockernext and its contributors. All three are GPL-3.0.

Taken over from them so far, changed and translated in December 2026:

- the way saved data is written one value at a time (`core/store.luau`)
- the agencies and the coordinates of stations and impound lots (`data/agencies.luau`)
- the list of uniformed officer models (`data/officer_models.luau`) and the idea of keeping officers calm (`duty/officers.luau`)
- reading and fitting car parts (`world/car_parts.luau`)
- the station and car badges (`scripts/lfr/icons`)
- the way a uniform is put on the player's own body and its list of clothing names (`duty/uniform.luau`, `data/clothes.luau`)
- the police protection on duty and the story pause (`duty/duty.luau`)
- the key and controller layout (`data/keys.luau`)

The list of police car versions (`data/cars.luau`) is from VISE's trainer, which has it from Kerosene by ACDevkit (MIT).

Some station positions are from the GTA VI Landmarks Data by [gtadb.org](https://map.gtadb.org) and contributors (CC BY 4.0), by way of Kerosene.

The mod runs on [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT) and uses its Luau libraries. They come with VISE and are not part of this repository.
