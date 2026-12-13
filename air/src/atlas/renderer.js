// [INPUT] 设备主题、球心位置和随插件分发的四份纹理。
// [OUTPUT] WebGL2 日月投影，缺少加速或丢失上下文时使用 Canvas 备用渲染。
// [POS] 仅重绘球面。导图连线、目录和光轨无需随自转刷新。
// [PROTOCOL] 资源署名见 assets/atlas/README.md。销毁后不上传纹理或触发重绘。
import maps from "../../assets/atlas/maps.json";
const pi = Math.PI,
  tau = 2 * pi,
  C = Math.cos,
  S = Math.sin;
const mix = (a, b, k) => a + (b - a) * k;
const smooth = (a, b, t) => {
  const u = Math.max(0, Math.min(1, (t - a) / (b - a)));
  return u * u * (3 - 2 * u);
};

export function createRenderer(initial, queue, signal) {
  const document = initial.ownerDocument;
  let surface = initial,
    dark = false,
    release = () => {};
  initial.dataset.credits =
    "Earth and clouds adapted from Solar System Scope, https://www.solarsystemscope.com/textures/ (https://creativecommons.org/licenses/by/4.0/). Moon adapted from NASA SVS, Ernie Wright, LROC and LOLA, https://svs.gsfc.nasa.gov/4720/";
  function decode(key) {
    const [type, data] = maps[key];
    const img = new document.defaultView.Image();
    img.src = "data:image/" + type + ";base64," + data;
    return img.decode().then(() => img);
  }

  let gpu = null;
  function renderer() {
    const gl = surface.getContext("webgl2", {
      antialias: false,
      preserveDrawingBuffer: true,
      depth: false,
      alpha: true,
      premultipliedAlpha: false,
      powerPreference: "low-power",
    });
    if (!gl) return null;
    release = () => {
      if (!gl.isContextLost()) gl.getExtension("WEBGL_lose_context")?.loseContext();
    };
    function compile(type, source) {
      const s = gl.createShader(type);
      gl.shaderSource(s, source);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(s));
      return s;
    }
    const program = gl.createProgram();
    const vs = compile(
      gl.VERTEX_SHADER,
      `#version 300 es
out vec2 uv;
void main(){
 vec2 a=vec2(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.);
 gl_Position=vec4(a,0.,1.);uv=vec2(a.x,-a.y);
}`,
    );
    const fs = compile(
      gl.FRAGMENT_SHADER,
      `#version 300 es
precision highp float;
in vec2 uv;
uniform sampler2D land,cloud,albedo,height;
uniform float angle,extent,day;
uniform bool night;
out vec4 outColor;
const float pi=3.14159265;
void main(){
 vec2 st=uv/extent;
 float r=length(st);
 float fade=smoothstep(0.,max(.002,fwidth(r)*1.3),1.-r);
 if(r>=1.){outColor=vec4(0.);return;}
 float z=sqrt(1.-dot(st,st));
 float roll=night?-.17:.12;
 vec2 a=mat2(cos(roll),-sin(roll),sin(roll),cos(roll))*st;
 float pitch=night?0.:.345;
 float lat=asin(clamp(a.y*cos(pitch)-z*sin(pitch),-1.,1.));
 float lon=atan(a.x,z*cos(pitch)+a.y*sin(pitch));
 vec2 q=vec2(.5+angle+.5*lon/pi,.5+lat/pi);
 float theta=night?2.45-1.89*day:2.52-1.93*day;
 float tilt=night?.48:.39;
 vec3 sun=vec3(-cos(tilt)*sin(theta),-sin(tilt)*sin(theta),cos(theta));
 vec3 rgb;
 if(night){
  vec2 stepX=vec2(1./1024.,0.),stepY=vec2(0.,1./512.);
  float dx=(textureLod(height,q+stepX,0.).g-textureLod(height,q-stepX,0.).g)*2.04/max(.43,cos(lat));
  float dy=(textureLod(height,q+stepY,0.).g-textureLod(height,q-stepY,0.).g)*2.04;
  vec3 n=vec3(a,z)+dx*vec3(-cos(lon),0.,sin(lon))+dy*vec3(sin(lon)*a.y,-cos(lat),cos(lon)*a.y);
  n.xy=mat2(cos(roll),sin(roll),-sin(roll),cos(roll))*n.xy;
  float v=max(.071,(texture(albedo,q).g-.6196)*1.36+.6196);
  float l=max(0.,dot(sun,normalize(n)));
  float lum=v*(.095+1.27*l/(l+z+.025)+.36*sqrt(l));
  rgb=lum*vec3(1.019,1.005,.978)+(vec3(3.,4.,6.)+(1.-min(1.,l*4.))*vec3(2.,4.,8.))/255.;
 }else{
  vec3 ground=texture(land,q).rgb;
  float clouds=texture(cloud,q+vec2(.014*(1.-day),0.)).g;
  float cl=min(.96,pow(clouds,.82)*(.82+.42*clouds));
  float n=dot(vec3(st,z),sun),lit=smoothstep(-.24,.33,n);
  float diffuse=.675*sqrt(max(0.,n))+.325*lit;
  float sea=clamp((ground.b-ground.r)*5.667,0.,1.);
  float spec=pow(max(0.,dot(vec3(st,z),vec3(-.29,-.1,.95))),38.)*sea;
  vec3 landColor=ground*vec3(.85,.89,.73)+(vec3(23.,27.,43.)+sea*vec3(2.,38.,55.)+spec*vec3(36.,44.,48.))/255.;
  rgb=mix(landColor,vec3(242.,244.,246.)/255.,cl)*diffuse;
  rgb+=(vec3(5.,11.,22.)+pow(1.-z,2.)*(.34+.66*lit)*vec3(68.,118.,167.)+lit*(1.-lit)*vec3(20.,31.,77.))/255.;
 }
 outColor=vec4(rgb,fade);
}`,
    );
    gl.attachShader(program, vs);
    gl.attachShader(program, fs);
    gl.linkProgram(program);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
    gl.useProgram(program);
    const uniform = (k) => gl.getUniformLocation(program, k);
    const mode = uniform("night"),
      day = uniform("day"),
      turn = uniform("angle"),
      extent = uniform("extent");
    let ready = 0,
      loadedTheme;
    const textures = [];
    for (const [i, key] of ["land", "cloud", "albedo", "height"].entries()) {
      const texture = gl.createTexture();
      textures.push({ texture, key });
      gl.activeTexture(gl.TEXTURE0 + i);
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texImage2D(
        gl.TEXTURE_2D,
        0,
        gl.RGBA,
        1,
        1,
        0,
        gl.RGBA,
        gl.UNSIGNED_BYTE,
        new Uint8Array([128, 128, 128, 255]),
      );
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.uniform1i(uniform(key), i);
    }
    // 只解码当前主题的两张贴图。上传完成后不保留解码后的图片引用。
    function changeTheme(night) {
      loadedTheme = night;
      delete surface.dataset.ready;
      for (const [i, { texture, key }] of textures.entries()) {
        if (i >= 2 !== night) {
          if (ready & (1 << i)) {
            gl.activeTexture(gl.TEXTURE0 + i);
            gl.bindTexture(gl.TEXTURE_2D, texture);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
            gl.generateMipmap(gl.TEXTURE_2D);
            ready &= ~(1 << i);
          }
          continue;
        }
        decode(key)
          .then((img) => {
            if (signal.aborted || gl.isContextLost() || loadedTheme !== night) return;
            gl.activeTexture(gl.TEXTURE0 + i);
            gl.bindTexture(gl.TEXTURE_2D, texture);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
            gl.generateMipmap(gl.TEXTURE_2D);
            ready |= 1 << i;
            queue();
          })
          .catch(() => {
            if (!signal.aborted) console.warn("Air 贴图解码失败", key);
          });
      }
    }
    return (lon, illum, r) => {
      if (loadedTheme !== dark) changeTheme(dark);
      if ((ready & (dark ? 12 : 3)) !== (dark ? 12 : 3)) return false;
      gl.viewport(0, 0, surface.width, surface.height);
      gl.uniform1f(day, illum);
      gl.uniform1f(turn, lon / 360);
      gl.uniform1f(extent, r / 94);
      gl.uniform1i(mode, dark ? 1 : 0);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      return true;
    };
  }

  function portable() {
    const field = surface.cloneNode(false);
    surface.replaceWith(field);
    surface = field;
    const size = 232,
      texture = document.createElement("canvas");
    texture.width = texture.height = size;
    const g = texture.getContext("2d"),
      p = g.createImageData(size, size),
      points = [[], []];
    let pack = null;
    const grab = (key) =>
      decode(key).then((img) => {
        const tile = document.createElement("canvas");
        tile.width = 1024;
        tile.height = 512;
        const c = tile.getContext("2d");
        c.drawImage(img, 0, 0, 1024, 512);
        return c.getImageData(0, 0, 1024, 512).data;
      });
    Promise.all(["land", "cloud", "albedo", "height"].map(grab))
      .then((values) => {
        if (!signal.aborted) {
          pack = values;
          queue();
        }
      })
      .catch(() => {
        if (!signal.aborted) console.warn("Air 备用贴图解码失败");
      });
    for (let night = 0; night < 2; night++) {
      const roll = night ? -0.17 : 0.12,
        pitch = night ? 0 : 0.345;
      const data = points[night];
      for (let j = 0; j < size; j++)
        for (let i = 0; i < size; i++) {
          const u = ((i + 0.5) * 2) / size - 1,
            v = ((j + 0.5) * 2) / size - 1;
          if (u * u + v * v >= 1) continue;
          const z = Math.sqrt(1 - u * u - v * v),
            x = u * C(roll) + v * S(roll),
            y = v * C(roll) - u * S(roll);
          const b = 0.5 + Math.asin(Math.max(-1, Math.min(1, y * C(pitch) - z * S(pitch)))) / pi;
          const lon = 0.5 + Math.atan2(x, z * C(pitch) + y * S(pitch)) / tau;
          const idx = (i + j * size) * 4;
          data.push(idx, lon * 1024, Math.max(1, Math.min(510, Math.floor(b * 512))) * 4096, u, v, z);
          p.data[idx + 3] = Math.min(255, z * z * size * 64);
        }
    }
    const film = surface.getContext("2d");
    return (lon, day, r) => {
      if (!pack) return false;
      const [earth, cloud, moon, elevation] = pack,
        Sky = points[+dark],
        pixel = p.data;
      const theta = dark ? 2.45 - 1.89 * day : 2.52 - 1.93 * day,
        tilt = dark ? 0.48 : 0.39;
      const l = -C(tilt) * S(theta),
        m = -S(tilt) * S(theta),
        n = C(theta);
      for (let j = 0; j < Sky.length; j += 6) {
        const idx = Sky[j],
          s = Sky[j + 1] + (1024 * lon) / 360,
          base = Sky[j + 2],
          x = Sky[j + 3],
          y = Sky[j + 4],
          z = Sky[j + 5];
        const i = Math.floor(s),
          a = base + (i & 1023) * 4,
          b = base + ((i + 1) & 1023) * 4,
          f = s - i;
        const light = l * x + m * y + n * z;
        if (dark) {
          const slope = (elevation[a + 4] - elevation[a - 4] + elevation[a + 4096] - elevation[a - 4096]) * 0.004;
          const sun = Math.max(0, light + slope);
          const value =
            Math.max(18, (mix(moon[a + 1], moon[b + 1], f) - 158) * 1.36 + 158) *
            (0.095 + (1.27 * sun) / (sun + z + 0.025) + 0.36 * Math.sqrt(sun));
          pixel[idx] = value * 1.02 + 4;
          pixel[idx + 1] = value + 6;
          pixel[idx + 2] = value * 0.978 + 10;
        } else {
          const d = 0.675 * Math.sqrt(Math.max(0, light)) + 0.325 * smooth(-0.24, 0.33, light);
          const sea = Math.max(0, Math.min(1, (earth[a + 2] - earth[a]) / 45));
          const vapor = mix(cloud[a + 1], cloud[b + 1], f) / 255;
          for (let ch = 0; ch < 3; ch++) {
            const c =
              mix(earth[a + ch], earth[b + ch], f) * 0.8 +
              23 +
              ch * 9 +
              sea * (ch === 0 ? 2 : ch === 1 ? 39 : 56);
            pixel[idx + ch] =
              mix(c, 246, vapor) * d + 4 + ch * 8 + (1 - z) ** 2 * (56 + 44 * ch) * (0.35 + 0.65 * d);
          }
        }
      }
      g.putImageData(p, 0, 0);
      const dim = field.width,
        diameter = (dim * r) / 94,
        pad = (dim - diameter) / 2;
      film.clearRect(0, 0, dim, dim);
      film.drawImage(texture, pad, pad, diameter, diameter);
      return true;
    };
  }
  function onLoss(e) {
    if (signal.aborted) return;
    e.preventDefault();
    gpu = null;
    cpu = portable();
    surface.dataset.engine = "canvas";
    queue();
  }
  let cpu = null;
  try {
    gpu = renderer();
  } catch {
    gpu = null;
  }
  if (!gpu) cpu = portable();
  else surface.addEventListener("webglcontextlost", onLoss, { once: true });
  surface.dataset.engine = gpu ? "webgl" : "canvas";

  return {
    get surface() {
      return surface;
    },
    get accelerated() {
      return !!gpu;
    },
    draw(night, longitude, day, r) {
      dark = night;
      if (signal.aborted) return;
      const ready = (gpu || cpu)(longitude, day, r);
      if (ready && !surface.dataset.ready) surface.dataset.ready = "true";
    },
    destroy() {
      surface.removeEventListener("webglcontextlost", onLoss);
      release();
      surface.width = surface.height = 1;
      cpu = gpu = null;
    },
  };
}
