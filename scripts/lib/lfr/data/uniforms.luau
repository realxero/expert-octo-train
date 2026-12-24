--!strict
-- Which officer's clothes belong to which agency. The game has an officer model per department; its two-letter code is
-- in the comment (s_m_x_ha_policedispatch_00 = Hamlet).
local uniforms: { [string]: { m: string, f: string? } } = {
    klpd = { -- kl
        m = "0x48FA43A3052A9F80", -- vise-validate: model-hash
        f = "0x36CB5213A45139F9", -- vise-validate: model-hash
    },
    hpd = { -- ha
        m = "0x14D45C85EF35F23E", -- vise-validate: model-hash
        f = "0xCD6DE0990EEE91C2", -- vise-validate: model-hash
    },
    wbpd = { -- wb
        m = "0xE91A0B195DB4537F", -- vise-validate: model-hash
        f = "0x72EAD83E260C5ACE", -- vise-validate: model-hash
    },
    vcpd = { -- vc
        m = "0x905A787467808668", -- vise-validate: model-hash
        f = "0xD7514B926F90F07D", -- vise-validate: model-hash
    },
    vbpd = { -- vb
        m = "0x94158A5F6B0C450A", -- vise-validate: model-hash
        f = "0x1A9F44711FCC6BCE", -- vise-validate: model-hash
    },
    mcso = { -- mc
        m = "0x16073856C0BAC7F1", -- vise-validate: model-hash
        f = "0x027E03FE868F7130", -- vise-validate: model-hash
    },
    lcso = { -- lc
        m = "0xB626FC185E068812", -- vise-validate: model-hash
        f = "0x51E85DCDE2E476A1", -- vise-validate: model-hash
    },
    uscg = {
        m = "0x7C1609848CA49D85", -- vise-validate: model-hash
        f = "0x12CD96FF8452592A", -- vise-validate: model-hash
    },
    vdpd = { -- vd
        m = "0x201899B2A249F0FC", -- vise-validate: model-hash
        f = "0x1DBEF8DDE258D670", -- vise-validate: model-hash
    },
    lhp = { -- no female trooper is known yet: she gets the Leonard County one
        m = "0xCA1803977EEBCB17", -- vise-validate: model-hash
        f = "0x51E85DCDE2E476A1", -- vise-validate: model-hash
    },
    pgpd = { -- pg
        m = "0xABF1E9208E7F21EA", -- vise-validate: model-hash
        f = "0x21ADA89B44B3B02C", -- vise-validate: model-hash
    },
    wspd = { -- ws
        m = "0xBC5F27FD146C4DC7", -- vise-validate: model-hash
        f = "0x1D37423FBF83F041", -- vise-validate: model-hash
    },
    bvpd = { -- bv
        m = "0xD958FF6A147A4DFC", -- vise-validate: model-hash
        f = "0x6B3726AE056E0A24", -- vise-validate: model-hash
    },
    abpd = { -- ab
        m = "0xFB38739E1536B27F", -- vise-validate: model-hash
        f = "0xE0D227A44387B3E9", -- vise-validate: model-hash
    },
    capd = { -- ca
        m = "0x350EEC4E368CD615", -- vise-validate: model-hash
        f = "0x9FE46B49F4D9A5EA", -- vise-validate: model-hash
    },
}

return uniforms
