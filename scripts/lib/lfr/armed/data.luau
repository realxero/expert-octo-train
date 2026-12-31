--!strict
-- Made from content/armed-calls.json by tests/armed-content.py. Change the JSON, not this file.
type Lines = { [string]: { string } }
export type Person = { role: string, weapon: string, temper: string }
export type Version = { id: string, mode: string, people: { Person }, patience_s: number? }
export type Definition = { places: { string }, versions: { Version }, lines: Lines }
export type Temper = {
    give_up: number, run: number, hide: number, threaten: number, attack: number, relapse: number, lines: Lines,
}
export type Data = {
    schema_version: number, limits: { [string]: number }, calls: { [string]: Definition },
    tempers: { [string]: Temper }, officer: Lines, civilians: Lines, signs: Lines,
    witness_facts: Lines, directions: { string },
}
local data: Data = {
    ["schema_version"] = 1,
    ["limits"] = {
        ["case_s"] = 180,
        ["sign_min_s"] = 2,
        ["sign_max_s"] = 5,
        ["decision_s"] = 12,
        ["aim_s"] = 3,
        ["burst_s"] = 1.5,
        ["pause_s"] = 3,
        ["max_bursts"] = 3,
        ["max_fire_s"] = 4.5,
        ["run_s"] = 12,
        ["hide_s"] = 12,
        ["comply_s"] = 15,
        ["down_s"] = 12,
        ["report_s"] = 4,
        ["wait_s"] = 6,
        ["patience_s"] = 40,
    },
    ["calls"] = {
        ["lfr.armed.shots_fired"] = {
            ["places"] = {
                "arterial",
                "shopping_center",
                "drive_through",
                "beach_parking",
                "residential",
                "gas_station",
                "bar",
                "clothing_store",
            },
            ["versions"] = {
                {
                    ["id"] = "fireworks",
                    ["mode"] = "fireworks",
                    ["people"] = {
                        { ["role"] = "witness", ["weapon"] = "none", ["temper"] = "guarded" },
                        { ["role"] = "witness", ["weapon"] = "none", ["temper"] = "uneasy" },
                    },
                },
                {
                    ["id"] = "dispute",
                    ["mode"] = "dispute",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "guarded" },
                        { ["role"] = "witness", ["weapon"] = "none", ["temper"] = "guarded" },
                        { ["role"] = "victim", ["weapon"] = "none", ["temper"] = "uneasy" },
                    },
                },
                {
                    ["id"] = "gunfire",
                    ["mode"] = "gunfire",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "long_gun", ["temper"] = "volatile" },
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "uneasy" },
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "guarded" },
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "volatile" },
                    },
                },
            },
            ["lines"] = {
                ["dispatch"] = {
                    "Possible shots fired. A caller heard a string of sharp pops.",
                    "Check a report of gunfire. The caller heard it from outside.",
                    "Loud bangs reported in the area. Could be shots.",
                    "A caller heard two cracks close together. Check for possible gunfire.",
                },
                ["update"] = {
                    "The caller is staying out of sight. No description yet.",
                    "Dispatch has no confirmed source for the noise.",
                    "We're checking for other calls from that block.",
                    "The line went quiet. We still need a visual check.",
                },
                ["arrival"] = {
                    "You're in the reported area. Can you locate the source?",
                    "You're near the caller's pin. Check for anyone needing help.",
                    "Copy your arrival. Let us know what you hear.",
                    "You're on scene. Advise if we need to hold traffic.",
                },
                ["ending"] = {
                    "Copy your last. Closing the shots call.",
                    "Dispatch has your update. Clearing the noise report.",
                    "The report of gunfire is closed. Send any follow-up separately.",
                    "Received. We'll log your findings under the original call.",
                },
            },
        },
        ["lfr.armed.store_robbery"] = {
            ["places"] = { "gas_station", "clothing_store", "shopping_center" },
            ["versions"] = {
                {
                    ["id"] = "counter",
                    ["mode"] = "inside",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "guarded" },
                        { ["role"] = "clerk", ["weapon"] = "none", ["temper"] = "guarded" },
                    },
                },
                {
                    ["id"] = "doorway",
                    ["mode"] = "foot",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "knife", ["temper"] = "uneasy" },
                        { ["role"] = "clerk", ["weapon"] = "none", ["temper"] = "guarded" },
                        { ["role"] = "suspect", ["weapon"] = "none", ["temper"] = "guarded" },
                    },
                },
                {
                    ["id"] = "getaway",
                    ["mode"] = "car",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "volatile" },
                        { ["role"] = "clerk", ["weapon"] = "none", ["temper"] = "guarded" },
                        { ["role"] = "suspect", ["weapon"] = "none", ["temper"] = "uneasy" },
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "guarded" },
                    },
                },
            },
            ["lines"] = {
                ["dispatch"] = {
                    "Possible robbery at a store. The call came from the counter.",
                    "A store alarm just came in. Check for a possible robbery.",
                    "Caller reports a demand for cash at a shop. Details are limited.",
                    "Check a possible hold-up. The clerk's line cut out.",
                },
                ["update"] = {
                    "The store phone is busy. We're trying again.",
                    "No confirmed description. Check with the clerk when you can.",
                    "We don't know if anyone has left the store.",
                    "The alarm contact hasn't called back. No vehicle description yet.",
                },
                ["arrival"] = {
                    "Copy your arrival at the store. Advise if anyone needs aid.",
                    "You're at the reported address. Can you see the counter?",
                    "On scene at the shop. Let us know if you need another unit.",
                    "Store call is yours. We'll keep the line open.",
                },
                ["ending"] = {
                    "Copy the store update. Closing out the alarm call.",
                    "Dispatch has your report on the shop. Clearing the call.",
                    "Received. We'll attach any later calls from the clerk.",
                    "Closing the store incident. Send any further details on this channel.",
                },
            },
        },
        ["lfr.armed.knife"] = {
            ["places"] = {
                "arterial",
                "shopping_center",
                "drive_through",
                "beach_parking",
                "residential",
                "gas_station",
                "bar",
                "clothing_store",
            },
            ["versions"] = {
                {
                    ["id"] = "alone",
                    ["mode"] = "knife",
                    ["people"] = { { ["role"] = "suspect", ["weapon"] = "knife", ["temper"] = "uneasy" } },
                },
                {
                    ["id"] = "passerby",
                    ["mode"] = "knife",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "knife", ["temper"] = "guarded" },
                        { ["role"] = "witness", ["weapon"] = "none", ["temper"] = "guarded" },
                    },
                },
                {
                    ["id"] = "crowd",
                    ["mode"] = "knife",
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "knife", ["temper"] = "volatile" },
                        { ["role"] = "victim", ["weapon"] = "none", ["temper"] = "uneasy" },
                        { ["role"] = "witness", ["weapon"] = "none", ["temper"] = "guarded" },
                    },
                },
            },
            ["lines"] = {
                ["dispatch"] = {
                    "Caller saw what looked like a knife. Check on the person involved.",
                    "Possible knife in public. We have no clear description yet.",
                    "Check a disturbance. The caller mentioned a blade.",
                    "A caller backed away from a person holding something sharp.",
                },
                ["update"] = {
                    "No confirmed injuries. We're checking with the caller.",
                    "The caller has moved away. The exact spot may have changed.",
                    "We're asking anyone nearby to keep their distance.",
                    "The caller couldn't say what started this.",
                },
                ["arrival"] = {
                    "You're on scene for the knife report. Advise when you have contact.",
                    "Copy you're there. Let us know if you can talk to them.",
                    "You're at the last known location. Update us when you have a view.",
                    "Copy arrival. Do you need another unit to keep people back?",
                },
                ["ending"] = {
                    "Copy your update. Closing the knife report.",
                    "Received. The disturbance call is closed.",
                    "We'll put your last on the knife call. Clearing now.",
                    "Dispatch has your final update on the person with a possible blade.",
                },
            },
        },
        ["lfr.armed.hostage"] = {
            ["places"] = { "shopping_center", "residential", "gas_station", "bar", "clothing_store" },
            ["versions"] = {
                {
                    ["id"] = "short_fuse",
                    ["mode"] = "hostage",
                    ["patience_s"] = 22,
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "volatile" },
                        { ["role"] = "hostage", ["weapon"] = "none", ["temper"] = "uneasy" },
                    },
                },
                {
                    ["id"] = "standoff",
                    ["mode"] = "hostage",
                    ["patience_s"] = 38,
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "long_gun", ["temper"] = "guarded" },
                        { ["role"] = "hostage", ["weapon"] = "none", ["temper"] = "uneasy" },
                    },
                },
                {
                    ["id"] = "surrender_window",
                    ["mode"] = "hostage",
                    ["patience_s"] = 56,
                    ["people"] = {
                        { ["role"] = "suspect", ["weapon"] = "handgun", ["temper"] = "uneasy" },
                        { ["role"] = "hostage", ["weapon"] = "none", ["temper"] = "uneasy" },
                    },
                },
            },
            ["lines"] = {
                ["dispatch"] = {
                    "Possible hostage call. A caller says someone can't leave.",
                    "Check a report of a person being held against their will.",
                    "An open line picked up a voice asking to be let go. Possible hostage.",
                    "A caller reports someone blocking another person's way out. Check for a hostage.",
                },
                ["update"] = {
                    "We don't have a clear view from the caller's location.",
                    "No confirmed demands. We're keeping this channel clear.",
                    "The caller can't tell us who's speaking now.",
                    "We're still trying to reach the people involved.",
                },
                ["arrival"] = {
                    "Copy you're there. Advise when you have voice contact.",
                    "On scene at the possible hostage call. You have the channel.",
                    "You're at the location. Let us know if anyone comes out.",
                    "Copy your arrival. We'll hold routine traffic until you update us.",
                },
                ["ending"] = {
                    "Copy the final update. Closing the hostage call.",
                    "Received. Routine radio traffic can resume.",
                    "Dispatch has your report. We'll link any further calls to this one.",
                    "Clearing the hostage incident from the board. Follow up as needed.",
                },
            },
        },
    },
    ["tempers"] = {
        ["uneasy"] = {
            ["give_up"] = 0.48,
            ["run"] = 0.24,
            ["hide"] = 0.14,
            ["threaten"] = 0.09,
            ["attack"] = 0.05,
            ["relapse"] = 0.04,
            ["lines"] = {
                ["threatening"] = {
                    "Don't get any closer. I mean it.",
                    "I don't want to hurt you. Stay back.",
                    "One more step and I might do something stupid.",
                    "Give me some room or this gets worse.",
                    "Don't make me come at you.",
                },
                ["refusing"] = {
                    "No. I can't do that yet.",
                    "I heard you. Just give me a minute.",
                    "I can't move with you watching me.",
                    "Please don't ask me to do that.",
                    "No, I'm staying right here.",
                },
                ["wavering"] = {
                    "If I listen, what happens next?",
                    "I want to stop. I'm just scared.",
                    "Can you say it again, a little slower?",
                    "Are you really going to help me?",
                    "Maybe. Let me catch my breath.",
                },
                ["giving_up"] = {
                    "Okay. I'll do what you say.",
                    "I'm done. Please take it slow.",
                    "I'll keep my hands where you can see them.",
                    "I give up. Tell me where to stand.",
                    "I'm ready now. No more trouble.",
                },
                ["running"] = {
                    "I can't stay here!",
                    "I need to get away!",
                    "Let me go, please!",
                    "I'm sorry. I have to go!",
                    "Please don't follow me!",
                },
            },
        },
        ["guarded"] = {
            ["give_up"] = 0.31,
            ["run"] = 0.24,
            ["hide"] = 0.2,
            ["threaten"] = 0.17,
            ["attack"] = 0.08,
            ["relapse"] = 0.12,
            ["lines"] = {
                ["threatening"] = {
                    "That's close enough. Don't push me.",
                    "Try to grab me and I'll fight back.",
                    "Step away. I won't warn you twice.",
                    "Keep your distance if you want this to stay quiet.",
                    "Don't crowd me. I will push back.",
                },
                ["refusing"] = {
                    "No. I need a straight answer first.",
                    "That wasn't what we agreed to.",
                    "I'm not doing that on your word alone.",
                    "You haven't told me enough.",
                    "No deal. I'm staying put.",
                },
                ["wavering"] = {
                    "What exactly are you offering?",
                    "I might listen if we can slow this down.",
                    "Tell me what you need from me.",
                    "Can we do this one step at a time?",
                    "What if I agree to that?",
                },
                ["giving_up"] = {
                    "All right. You have my word.",
                    "We're done here. I'll cooperate.",
                    "I'm giving up. Watch my hands.",
                    "I'll stay still. You can come over.",
                    "You got me. I won't fight.",
                },
                ["running"] = {
                    "I'm leaving. Stay out of my way!",
                    "That's enough talk. I'm out!",
                    "I'm taking my chances!",
                    "I'm not sticking around!",
                    "I'm going. Don't come after me!",
                },
            },
        },
        ["volatile"] = {
            ["give_up"] = 0.12,
            ["run"] = 0.2,
            ["hide"] = 0.08,
            ["threaten"] = 0.27,
            ["attack"] = 0.33,
            ["relapse"] = 0.22,
            ["lines"] = {
                ["threatening"] = {
                    "Back off now or I'll make you!",
                    "You take one more step and we fight!",
                    "Stay away from me. I'm warning you!",
                    "You want trouble? Keep pushing!",
                    "Don't touch me or I'll hit back!",
                },
                ["refusing"] = {
                    "No! Quit telling me what to do!",
                    "Forget it. I'm through listening.",
                    "You don't get to decide that!",
                    "I said no. That's my answer.",
                    "Stop talking over me!",
                },
                ["wavering"] = {
                    "Wait. Give me a second to think.",
                    "You mean I can still stop this?",
                    "Hold on. Did you mean that?",
                    "I need a way out of this.",
                    "Maybe you're right. Just slow down.",
                },
                ["giving_up"] = {
                    "Enough! I give up.",
                    "Fine. I'm done fighting you.",
                    "All right! Look, I'm keeping still.",
                    "I quit. I'll follow your lead.",
                    "You win. I'm not going anywhere.",
                },
                ["running"] = {
                    "Move! I'm getting out of here!",
                    "I'm gone. Don't try to stop me!",
                    "Out of my way!",
                    "You'll have to catch me!",
                    "I'm not going with you!",
                },
            },
        },
    },
    ["officer"] = {
        ["order_drop_weapon"] = {
            "Police! Put the weapon down.",
            "Set it on the ground and let go.",
            "Drop the weapon. Keep your hands in sight.",
            "Put it down slowly. Let me see both hands.",
        },
        ["order_hands_up"] = {
            "Show me both hands.",
            "Hands up, palms out.",
            "Raise your hands where I can see them.",
            "Keep your hands high and open.",
        },
        ["talk"] = {
            "I'm listening. Tell me what happened.",
            "What's your name? I'd like to talk.",
            "What do you need right now?",
            "Start wherever you want. I'm here to listen.",
        },
        ["calm"] = {
            "Take a breath with me. We have time.",
            "I hear you. We can slow this down.",
            "One thing at a time. Let's keep talking.",
            "You can take a moment. I'm listening.",
        },
        ["offer_deal"] = {
            "Let them go and I'll hear you out.",
            "If they can walk away, we can talk about what you need.",
            "Let them leave. Then you and I can work this out.",
            "Give them room to go and I'll stay here to listen.",
        },
        ["ask_witness"] = {
            "What did you see from here?",
            "Can you tell me what happened?",
            "Who did you see, and where did they go?",
            "Did you see anyone with a weapon?",
        },
        ["wait_for_backup"] = {
            "Dispatch, I'll hold here for another unit.",
            "I'm on scene. Waiting on backup.",
            "I'll stay here until another officer arrives.",
            "Dispatch, let me know when help gets here.",
        },
        ["order_assault"] = {
            "All units, move in. Protect the people on scene.",
            "Team, go ahead. Keep everyone else clear.",
            "Move in now. Watch out for bystanders.",
            "Units on scene, move in together. Keep people safe.",
        },
    },
    ["civilians"] = {
        ["witness"] = {
            "I was here when it started.",
            "I saw some of it from here.",
            "I'll tell you what I remember.",
            "Go ahead, officer. I can answer a few questions.",
        },
        ["clerk"] = {
            "I was working the counter.",
            "They wanted the money from the register.",
            "I can tell you what happened at the till.",
            "I'm the one who was on shift.",
        },
        ["hostage"] = {
            "I'm free. Can I come over to you?",
            "I can move now. Where should I go?",
            "I'm away from them. Thank you.",
            "I'm out. Please stay with me.",
        },
    },
    ["signs"] = {
        ["give_up"] = {
            "Their shoulders drop and their head dips.",
            "They give a slow nod and relax their arms.",
            "They take a long breath and stand still.",
        },
        ["run"] = {
            "They glance past you and shift onto their toes.",
            "They turn sideways and look down the street.",
            "They look over one shoulder and take a step back.",
        },
        ["hide"] = {
            "They duck their head and glance to one side.",
            "They lower their shoulders and look around.",
            "They edge sideways, looking away from you.",
        },
        ["threaten"] = {
            "Their voice rises and their stance widens.",
            "They lift their chin and lean forward.",
            "Their jaw tightens as they turn toward you.",
        },
        ["attack"] = {
            "They shift their weight forward and square their shoulders.",
            "Their eyes fix on you and their arms tense.",
            "They go quiet and take a quick step forward.",
        },
        ["relapse"] = {
            "They glance away and start to pull back.",
            "They suddenly tense up and look around.",
            "Their feet shift and their shoulders tighten.",
        },
    },
    ["witness_facts"] = {
        ["count"] = {
            "I counted {count}.",
            "My best count is {count}.",
            "I got a good look at {count}.",
            "I saw {count} for sure.",
        },
        ["armed"] = {
            "I saw a weapon.",
            "Someone had a weapon. I saw it clearly.",
            "I did see a weapon there.",
            "There was a weapon. I'm sure of that.",
        },
        ["unarmed"] = {
            "I didn't see a weapon.",
            "Nobody I saw was holding a weapon.",
            "I saw no sign of a weapon.",
            "I couldn't spot any weapons.",
        },
        ["direction"] = {
            "I saw someone head {direction}.",
            "Someone went {direction} from here.",
            "I saw movement to the {direction}.",
            "I looked {direction} and saw someone leaving.",
        },
        ["harmless"] = {
            "Those were fireworks. I saw the sparks.",
            "It was fireworks. I watched them go off.",
            "The noise came from fireworks. I saw the flashes.",
            "I saw a little burst of color after every pop. Fireworks.",
        },
    },
    ["directions"] = { "north", "east", "south", "west" },
}
return data
