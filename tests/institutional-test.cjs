const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const base = 'https://oyag.cledemilsonoliveira.com';
const routes = ['/academy/', '/finance/', '/?view=marketplace', '/community/'];
const pages = [ ['index.html', 'proposito'], ['oyag/index.html', 'caminhos'] ];
for (const [file,id] of pages) {
  const html = fs.readFileSync(path.join(root,file), 'utf8');
  const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map(x=>x[1]);
  assert.equal(new Set(ids).size, ids.length, `${file}: IDs duplicados`);
  const section = html.match(new RegExp(`<section[^>]*id="${id}"[^>]*>([\\s\\S]*?)<\\/section>`));
  assert.ok(section,`${file}: seção institucional ausente`);
  for(const route of routes) assert.ok(section[1].includes(`href="${base}${route}"`),`${file}: destino ausente ${route}`);
  assert.equal([...section[1].matchAll(/class="oyag-access-card /g)].length,4);
  assert.match(html,/institutional\.css\?v=1/);
  for (const name of ['Conhecimento','Recursos','Mobilidade','Liberdade']) assert.ok(section[1].includes(name));
}
const home = fs.readFileSync(path.join(root,'index.html'),'utf8');
for (const id of ['homeHeadline','homeIntro','homePurpose','homeVision','homeValues','areas','publicPromotions','publicSocials','contato','avaliacoes']) assert.match(home,new RegExp(`id="${id}"`));
for (const route of ['/auto-spa/','/digital/','/acougueiro/','/projetos/','/educacao/','/comercio/','/oyag/','/parcerias/']) assert.ok(home.includes(`href="${route}"`) && fs.existsSync(path.join(root,route,'index.html')));
const landing = fs.readFileSync(path.join(root,'oyag/index.html'),'utf8');
for (const id of ['painel','demoTitle','demoContent','themeToggle','menuToggle','modulos']) assert.match(landing,new RegExp(`id="${id}"`));
for (const action of ['login','signup']) assert.ok(landing.includes(`href="${base}/?action=${action}"`));
console.log('Jornada institucional: 2 páginas, 8 destinos, 4 pilares por página e contratos de interface existentes: OK');
