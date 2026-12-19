// [INPUT] 手绘路径、本机 Playwright 的 Chromium 和 FFmpeg。
// [OUTPUT] 试用页专用的 800 × 400 无声短片，24 帧每秒，共 12 秒。
// [POS] 素材源文件，不随扩展分发。普通构建直接使用已生成的视频。
// [PROTOCOL] 仅在需要重绘时运行，参数为新文件路径，保留已有版本。
const output = process.argv[2];
if (!output || !output.endsWith(".webm")) throw Error("用法：node air/assets/make-coast.cjs <输出.webm>");
const {chromium}=require(process.env.AIR_VIDEO_PLAYWRIGHT || "playwright");
const fs=require('node:fs'), {spawn}=require("node:child_process"), {once}=require("node:events");
(async()=>{
  if (fs.existsSync(output)) throw Error("目标已存在，请指定新文件");
  const browser=await chromium.launch({headless:true,executablePath:process.env.AIR_VIDEO_CHROMIUM,args:['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']});
  try {
    const pg=await browser.newPage();
    await pg.evaluate(()=>{
      const cv=document.createElement('canvas');cv.width=800;cv.height=400;
      const c=cv.getContext('2d'),tau=2*Math.PI;
      const path=(d,color,width)=>{const s = new Path2D(d);if(width){c.strokeStyle=color;c.lineWidth=width;c.stroke(s)}else{c.fillStyle=color;c.fill(s)}};
      const r=(x,y,w,h,color)=>{c.fillStyle=color;c.fillRect(x,y,w,h)};
      const disc=(x,y,size,color)=>{c.fillStyle=color;c.beginPath();c.arc(x,y,size,0,tau);c.fill()};
      c.lineCap='round';
      const ink='#203a38', teal='#2e5752', snow='#fff2cf', warm='#da633e';
      window.frame=(t)=>{
        const sky=c.createLinearGradient(0,0,0,240);sky.addColorStop(0,'#99c6c6');sky.addColorStop(1,'#f6e5bc');
        r(0,0,800,240,sky);
        disc(251,121,53,'#ffecb0');
        for(const [x,y,scale] of [[26,82,1],[358,44,.6],[157,136,.8],[684,96,.73]]){
          c.save();c.translate(x+5*Math.sin(t*tau),y);c.scale(scale,scale);
          path('M0 9 C35 8 42 10 58 6 C85 -5 87 0 108 4 L178 10Z','#ffefd290');c.restore();
        }
        path('M0 174L21 180L53 177L68 190L133 192L175 216L240 223L284 217L310 204L392 198L427 182L496 190L536 174L577 163L635 162L723 143L800 118V255H0Z','#a7bdb0');
        path('M0 195L35 208L114 216L172 235L433 230L502 202L542 200L556 187L643 176L713 160L800 155V257H0Z','#80a59b');
        const sea=c.createLinearGradient(0,226,0,400);sea.addColorStop(0,'#559692');sea.addColorStop(1,'#164852');
        r(0,226,800,174,sea);
        r(0,225,800,2,'#fff6d8');
        for(let a=0;a<36;a++){
          let x=250+Math.sin(a*1.4)*a*.96+Math.cos(t*tau+a)*6;
          let y=227+Math.pow(a/36,1.46)*152;
          r(x-16-a*.62,y,20+Math.abs(40*Math.cos(t*tau+a)) + a*.9, a<20?1.6:2.2,'#fbe6b3b8');
        }
        for(let a=0;a<88;a++){
          const x=(a*317)%800+Math.sin(t*tau+a)*7,y=235+(a*59)%162;
          r(x,y,5+(a*11)%31,1.35,'#d4ebd964');
        }
        // 灯塔、岸石、雪松与背光的山脊。
        path('M476 252L498 243L506 235L526 230L542 213L577 202L592 195L631 193L670 188L690 201L710 198L745 216L786 221L800 215V259H476Z',teal);
        path('M490 250L526 233L543 216L558 211L568 205L607 195L637 197L663 189L683 199L665 202L620 201L605 211L567 212L552 230L524 233Z','#a4ab72');
        path('M598 201L610 96L632 96L646 201Z',snow);
        path('M621 201L621 96L632 96L646 201Z','#d0c0a3');
        path('M605 136L607 117L635 117L638 136Z M601 176L603 156L640 156L643 176Z',warm);
        path('M621 136L621 117L635 117L638 136Z M621 176L621 156L640 156L643 176Z','#a44336');
        r(611,141,4,9,teal);r(607,181,6,18,teal);
        r(603,93,36,5,ink);r(601,89,40,1,ink);for(let x=603;x<=639;x+=6)r(x,89,1,4,ink);
        r(611,74,20,19,ink);r(613,77,16,13,'#f7bd63');
        disc(621+5.5*Math.sin(t*tau*4),83,4,'#fffbd0');
        r(619,76,1,15,ink);path('M607 75L621 62L635 75Z',ink);
        r(620,54,1.5,10,ink);disc(621,55,2,ink);
        r(646,181,30,17,'#e0d4b5');path('M642 182L647 172H671L679 182Z',warm);r(655,188,4,9,ink);
        for(const [x,y,s] of [[578,210,.64],[681,201,.65],[693,205,.85],[706,210,.52],[715,212,.69],[744,220,.4],[760,221,.51]]){
          c.save();c.translate(x,y);c.scale(s,s);path('M0 0V-40M-10 -10L0 -39L10 -10L4 -11L13 -3L-13 -3L-4 -11Z',ink);c.restore();
        }
        path('M372 280L407 271L436 268L457 256L516 248L541 240L566 238L592 228L642 229L676 212L719 215L753 226L800 224V315L730 303L691 287L600 271L541 283L482 277Z',ink);
        path('M383 280L440 267L460 255L508 251L556 239L580 238L602 228L641 228L671 215L696 210L696 215L641 231L600 233L559 245L519 259L459 263L443 272Z','#c78258');
        path('M744 400L800 268V400Z M0 400V334L35 329L67 350L121 356L178 391L222 399Z',ink);
        path('M0 335L31 330L67 349L121 356L149 375L96 360L65 360Z','#986650');
        // 帆船随短浪起伏，改变播放速度时能清楚看到横移速度的差异。
        const bx=-100+t*990,by=316+3*Math.sin(t*tau*5);
        c.save();c.translate(bx,by);
        for(let a=0;a<4;a++)r(-76-a*9,6+a*2,96-14*a,1.5,'#f4e7c7bb');
        c.rotate(.045*Math.sin(t*tau*6));
        path('M-24 2L-36 -9L41 -11L25 2Z','#152f36');r(-28,-8,57,3,warm);
        r(-2,-78,1.6,67,ink);path('M-4 -75Q-13 -53 -35 -17L-4 -15Z',snow);
        path('M3 -69L36 -17L4 -14Z','#f4b151');path('M-2 -78L-17 -74L-2 -70Z',warm);
        c.restore();
        for(let a=0;a<3;a++){const vx=420+29*a+19*Math.cos(t*tau+a*.2), vy=103+a*13+10*Math.sin(t*tau+.7*a);
          c.save();c.translate(vx,vy);const dy=4*Math.cos(5*t*tau+a)-2;
          path('M-10 '+dy+'Q-3 -3 0 1Q3 -4 10 '+dy,ink,1.6);c.restore();}
        return cv.toDataURL().split(',')[1];
      };
    });
    const out=spawn("ffmpeg",["-hide_banner","-loglevel","error","-n","-f","image2pipe","-framerate","24","-i","-","-an","-c:v","libvpx-vp9","-crf","34","-b:v","0","-threads","3","-row-mt","1","-pix_fmt","yuv420p",output],{stdio:['pipe','ignore','inherit']});
    const done=once(out,'close');
    for(let i=0;i<288;i++){
      const buf=Buffer.from(await pg.evaluate(i=>window.frame(i/288),i),'base64');
      if(!out.stdin.write(buf))await once(out.stdin,'drain');
    }
    out.stdin.end();const [code]=await done; if(code!==0)throw Error("ffmpeg: "+code);
    console.log(fs.statSync(output).size);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
