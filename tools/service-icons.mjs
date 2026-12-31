// SPDX-License-Identifier: GPL-3.0-only
// Optional source for the checked-in icons. Run from the repository root
// with node tools/service-icons.mjs. No network or game data is used.
import { writeFileSync } from "node:fs";

// Original LFR map symbols. Drawn on a 64-unit square and sampled at 128 px.
const ink = "0B1624", white = "F8FCFF", amber = "FFBE30";
function picture(id) {
    const layers = [];
    const shape = (color, hit) => layers.push({rgb: color.match(/../g).map(c=>parseInt(c,16)), hit});
    const oval = (x,y,w,h,c) => shape(c,(a,b)=>((a-x)/w)**2+((b-y)/h)**2<=1);
    const dot = (x,y,r,c) => oval(x,y,r,r,c);
    const box = (x,y,w,h,r,c) => shape(c,(a,b)=>
        Math.max(0,Math.abs(a-x-w/2)-w/2+r)**2+Math.max(0,Math.abs(b-y-h/2)-h/2+r)**2<=r*r);
    const poly = (p,c) => shape(c,(x,y)=>{
        let hit=false;
        for (let i=0,j=p.length-2;i<p.length;j=i,i+=2) {
            const u=p[i],v=p[i+1],a=p[j],b=p[j+1];
            if ((v>y)!==(b>y) && x < (a-u)*(y-v)/(b-v)+u) hit=!hit;
        }
        return hit;
    });
    const line = (p,w,c) => {
        for(let i=2;i<p.length;i+=2) {
            const x=p[i-2],y=p[i-1],u=p[i]-x,v=p[i+1]-y;
            shape(c,(a,b)=>{
                const f=Math.max(0,Math.min(1,((a-x)*u+(b-y)*v)/(u*u+v*v)));
                return (a-x-f*u)**2+(b-y-f*v)**2<=w*w/4;
            });
        }
    };
    const colors = {ems:"D61743", tow:amber, fire:"DA3907", coroner:"7440AB",
        helicopter:"00769C", roadblock:"DE520D", spike_strip:ink, k9:"067D5C", transport:"3B4B9D"};
    const c=colors[id]||"1458B5";
    dot(32,32,31,ink);
    dot(32,32,28.5,white);
    dot(32,32,26,c);
    switch (id) {
    case "ems":
        box(25,13,14,38,1.8,white);
        box(13,25,38,14,1.8,white);
        line([14,33,24,33,28,28,33,37,37,32,50,32],2.6,c);
        break;
    case "tow":
        box(29,7,6,11,0,ink);
        box(20,15,24,12,3,ink);
        for(const x of [23,31,39]) poly([x-2,24,x+2,18,x+6,18,x+2,24],amber);
        line([32,26,32,32,39,37,39,42,36,46,32,48,26,48,21,44,20,39],6.5,ink);
        poly([16.5,40,19,32,24,40],ink);
        break;
    case "fire":
        poly([32,10,41,20,42,28,46,24,49,33,48,40,44,46,37,51,27,51,20,47,
            16,41,15,35,18,26,23,30,25,22,30,18],white);
        poly([32,52,25,45,24,39,27,34,29,37,34,27,37,35,40,40,39,45],c);
        break;
    case "coroner":
        oval(32,28,17,15,white);
        box(22,35,20,14,4,white);
        dot(25,29,5,c);
        dot(39,29,5,c);
        poly([32,33,28.5,39,35.5,39],c);
        box(27,43,3,8,1,c);
        box(34,43,3,8,1,c);
        break;
    case "helicopter":
        line([19,17,49,17],4,white);
        box(32,17,5,8,1,white);
        poly([24,28,29,23,41,23,49,28,53,35,51,39,43,41,28,41,22,35,
            14,33,10,22,15,22,19,28],white);
        poly([39,27,43,28,49,34,40,34],c);
        box(30,27,6,7,1,c);
        line([31,40,31,45,43,45,43,40],3.4,white);
        line([25,46,46,46,49,44],3.8,white);
        break;
    case "roadblock":
        for(const x of [18,40]) {
            box(x,19,6,28,1,white);
            dot(x+3,18,4.4,"FFE45A");
            box(x-3,44,12,4,1,white);
        }
        box(11,23,42,16,2,ink);
        box(12,24,40,14,1,white);
        for(const x of [13,25,37]) poly([x,37,x+7,25,x+14,25,x+7,37],c);
        break;
    case "spike_strip":
        box(11,37,42,7,2,amber);
        for(const x of [17,27,37,47]) {
            poly([x-4,35,x-1,19,x+4,35],white);
            dot(x,40.5,1.6,ink);
        }
        break;
    case "k9":
        for(const [x,y] of [[17,28],[26,20],[38,20],[47,28]]) oval(x,y,4.6,6.5,white);
        poly([17,43,20,37,27,30,32,29,37,30,44,37,47,43,45,48,40,50,32,48,
            24,50,19,48],white);
        break;
    case "transport":
        box(16,15,32,30,5,white);
        for(const x of [18,40]) box(x,41,6,9,2,white);
        box(19,20,26,12,1,c);
        for(const x of [24,30.5,37]) box(x,19,3,14,0,white);
        for(const x of [22,42]) dot(x,38,2.7,c);
        box(28,37,8,3,1,c);
        break;
    default: {
        const digit=Number(id.slice(5));
        const numbers = [
            [25,25,33,19,33,45,25,45,41,45],
            [24,24,28,19,36,19,40,23,40,28,24,43,24,45,40,45],
            [24,19,39,19,39,23,31,31,37,31,41,35,41,41,37,45,27,45,23,41],
            [39,45,39,19,35,19,22,35,22,37,44,37],
            [40,19,25,19,24,31,36,31,40,35,40,41,36,45,28,45,24,41],
            [39,19,32,19,25,26,24,38,27,44,36,45,41,41,41,34,37,30,30,30,24,35]
        ];
        if (!numbers[digit-1]) throw Error("unknown icon "+id);
        poly([11,15,23,11,32,8,41,11,53,15,52,35,47,44,40,50,32,55,24,50,17,44,12,35],white);
        line(numbers[digit-1],6,c);
    }}
    return layers.reverse();
}

function render(id,size=128,samples=4) {
    const layers = picture(id), data = [];
    for(let y=0;y<size;y++) for(let x=0;x<size;x++) {
        let r=0,g=0,b=0,n=0;
        for(let j=0;j<samples;j++) for(let i=0;i<samples;i++) {
            const u=64*(x+(i+0.5)/samples)/size,v=64*(y+(j+0.5)/samples)/size;
            for(const {rgb,hit} of layers) if (hit(u,v)) {
                r+=rgb[0];g+=rgb[1];b+=rgb[2];n++;
                break;
            }
        }
        data.push(n ? [Math.round(r/n),Math.round(g/n),Math.round(b/n),Math.round(255*n/(samples*samples))] : [0,0,0,0]);
    }
    return data;
}

const names = ["ems","tow","fire","coroner","helicopter","roadblock","spike_strip","k9","transport",
    "unit_1","unit_2","unit_3","unit_4","unit_5","unit_6"];

// Deterministic indexed PNG. An uncompressed DEFLATE stream keeps the art
// reproducible without an image library. The distribution ZIP compresses it.
function png(w,h,pixels,indexed=true) {
    const be = v => [v>>>24,(v>>>16)&255,(v>>>8)&255,v&255];
    function chunk(type,data) {
        const a=Array.from(type,c=>c.charCodeAt(0)).concat(data);
        let crc=-1;
        for (const b of a) {
            crc^=b;
            for(let bit=0;bit<8;bit++) crc=(crc>>>1)^((crc&1)?0xEDB88320:0);
        }
        return be(data.length).concat(a,be(~crc));
    }
    const ids = new Map(), colors=[], alpha=[], raw=[];
    for(let i=0;i<w*h;i++) {
        if (i%w===0) raw.push(0);
        const rgba=pixels[i];
        if (!indexed) {raw.push(...rgba);continue;}
        const key=rgba.join(",");
        if(!ids.has(key)) {
            if(ids.size===256) throw Error("palette overflow");
            ids.set(key,ids.size);
            colors.push(rgba[0],rgba[1],rgba[2]);
            alpha.push(rgba[3]);
        }
        raw.push(ids.get(key));
    }
    const z=[120,1];
    for(let i=0;i<raw.length;i+=65535) {
        const n=Math.min(65535,raw.length-i);
        z.push(i+n===raw.length?1:0,n&255,n>>>8,~n&255,~n>>>8&255);
        for(let j=i;j<i+n;j++) z.push(raw[j]);
    }
    let a=1,b=0;
    for(const n of raw){a=(a+n)%65521;b=(b+a)%65521;}
    z.push(...be((b<<16)|a));
    return Uint8Array.from([137,80,78,71,13,10,26,10].concat(
        chunk("IHDR",[...be(w),...be(h),8,indexed?3:6,0,0,0]),
        indexed?chunk("PLTE",colors).concat(chunk("tRNS",alpha)):[],
        chunk("IDAT",z),chunk("IEND",[])));
}

for (const name of names) {
    writeFileSync("scripts/lfr/icons/"+name+".png", png(128,128,render(name)));
}
