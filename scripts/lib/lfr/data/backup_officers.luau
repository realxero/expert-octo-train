--!strict
-- Which officers come as backup: the ones each department has on the street and sends to calls. No boat or helicopter crews,
-- and nobody from the beach or the airport. From data/officer_agencies, where the names come from.
local officers: { [string]: { string } } = {
    abpd = {
        "0xE0D227A44387B3E9", -- vise-validate: model-hash; s_f_x_ab_policedispatch_00
        "0xFB38739E1536B27F", -- vise-validate: model-hash; s_m_x_ab_policedispatch_00
    },
    bvpd = {
        "0x3FE601453841B7C1", -- vise-validate: model-hash; s_f_x_bv_policeambient_00
        "0x6B3726AE056E0A24", -- vise-validate: model-hash; s_f_x_bv_policedispatch_00
        "0x98DE1B2A94C0E721", -- vise-validate: model-hash; s_m_x_bv_policeambient_00
        "0xD958FF6A147A4DFC", -- vise-validate: model-hash; s_m_x_bv_policedispatch_00
    },
    capd = {
        "0xED75019EC9F6E151", -- vise-validate: model-hash; s_f_x_ca_policeambient_00
        "0x9FE46B49F4D9A5EA", -- vise-validate: model-hash; s_f_x_ca_policedispatch_00
        "0x2E713F3A837DDE71", -- vise-validate: model-hash; s_m_x_ca_policeambient_00
        "0x350EEC4E368CD615", -- vise-validate: model-hash; s_m_x_ca_policedispatch_00
    },
    hpd = {
        "0x2B13D818F3E5E50D", -- vise-validate: model-hash; s_f_x_ha_policeambient_00
        "0xCD6DE0990EEE91C2", -- vise-validate: model-hash; s_f_x_ha_policedispatch_00
        "0xEAF0F93068C22048", -- vise-validate: model-hash; s_m_x_ha_policeambient_00
        "0x14D45C85EF35F23E", -- vise-validate: model-hash; s_m_x_ha_policedispatch_00
    },
    kcso = {
        "0x3B070EE77EACCE7E", -- vise-validate: model-hash; s_f_x_kc_policeambient_00
        "0xCD43F95909C75EBE", -- vise-validate: model-hash; s_f_x_kc_policedispatch_00
        "0x5F3CE8B799B5FDBD", -- vise-validate: model-hash; s_m_x_kc_policeambient_00
        "0x291D791AC94A7815", -- vise-validate: model-hash; s_m_x_kc_policedispatch_00
    },
    klpd = {
        "0x36CB5213A45139F9", -- vise-validate: model-hash; s_f_x_kl_policedispatch_00
        "0x48FA43A3052A9F80", -- vise-validate: model-hash; s_m_x_kl_policedispatch_00
    },
    lcso = {
        "0xC3710A826B814AD4", -- vise-validate: model-hash; s_f_x_lc_policeambient_00
        "0x51E85DCDE2E476A1", -- vise-validate: model-hash; s_f_x_lc_policedispatch_00
        "0x95B5EA049863CC93", -- vise-validate: model-hash; s_m_x_lc_policeambient_00
        "0xB626FC185E068812", -- vise-validate: model-hash; s_m_x_lc_policedispatch_00
    },
    lhp = {
        "0xCA1803977EEBCB17", -- vise-validate: model-hash; Leonida Highway Patrol
    },
    lxso = {
        "0x04A809E3AC04CBC5", -- vise-validate: model-hash; s_f_x_lx_policeambient_00
        "0x8B7C3775D51AD4D4", -- vise-validate: model-hash; s_f_x_lx_policedispatch_00
        "0x59D92C7037B22B6B", -- vise-validate: model-hash; s_m_x_lx_policeambient_00
        "0x19BB042A267E2A4F", -- vise-validate: model-hash; s_m_x_lx_policedispatch_00
    },
    mcso = {
        "0xD76B8C486AFE330F", -- vise-validate: model-hash; s_f_x_mc_policeambient_00
        "0x027E03FE868F7130", -- vise-validate: model-hash; s_f_x_mc_policedispatch_00
        "0xFCD7E3A6DE7A1CA3", -- vise-validate: model-hash; s_m_x_mc_policeambient_00
        "0x16073856C0BAC7F1", -- vise-validate: model-hash; s_m_x_mc_policedispatch_00
    },
    pgpd = {
        "0x420981563ABB7F00", -- vise-validate: model-hash; s_f_x_pg_policeambient_00
        "0x21ADA89B44B3B02C", -- vise-validate: model-hash; s_f_x_pg_policedispatch_00
        "0x9A48388B0AD1E29F", -- vise-validate: model-hash; s_m_x_pg_policeambient_00
        "0xABF1E9208E7F21EA", -- vise-validate: model-hash; s_m_x_pg_policedispatch_00
    },
    uscg = {
        "0x12CD96FF8452592A", -- vise-validate: model-hash; National Coast Guard, female
        "0x7C1609848CA49D85", -- vise-validate: model-hash; National Coast Guard, male
    },
    vbpd = {
        "0x104FC936332E200B", -- vise-validate: model-hash; s_f_x_vb_policeambient_00
        "0x1A9F44711FCC6BCE", -- vise-validate: model-hash; s_f_x_vb_policedispatch_00
        "0x0BAF7D0D002F6FFE", -- vise-validate: model-hash; s_m_x_vb_policeambient_00
        "0x94158A5F6B0C450A", -- vise-validate: model-hash; s_m_x_vb_policedispatch_00
    },
    vcpd = {
        "0xD7514B926F90F07D", -- vise-validate: model-hash; s_f_x_vc_policedispatch_00
        "0x905A787467808668", -- vise-validate: model-hash; s_m_x_vc_policedispatch_00
    },
    vdpd = {
        "0x1DBEF8DDE258D670", -- vise-validate: model-hash; s_f_x_vd_policedispatch_00
        "0x201899B2A249F0FC", -- vise-validate: model-hash; s_m_x_vd_policedispatch_00
    },
    wbpd = {
        "0x2521655E94E6119F", -- vise-validate: model-hash; s_f_x_wb_policeambient_00
        "0x72EAD83E260C5ACE", -- vise-validate: model-hash; s_f_x_wb_policedispatch_00
        "0x0956BA27F24BBCB1", -- vise-validate: model-hash; s_m_x_wb_policeambient_00
        "0xE91A0B195DB4537F", -- vise-validate: model-hash; s_m_x_wb_policedispatch_00
    },
    wspd = {
        "0x1D37423FBF83F041", -- vise-validate: model-hash; s_f_x_ws_policedispatch_00
        "0xBC5F27FD146C4DC7", -- vise-validate: model-hash; s_m_x_ws_policedispatch_00
    },
}

return officers
