// Pure projection math. User-defined allocations never initiate transactions.
const baseBounds={hours:[0.25,24],hourly:[0.01,100000],target:[1,1e10],netRate:[-10,10]};
const legacyBounds={commission:[0,100],commissionable:[0,100],pension:[0,100],tithe:[0,100],contribution:[0,100],operatingPercent:[0,100],fixedCosts:[0,1e8]};
function numeric(input,name,min,max){
 const n=input[name];if(typeof n!=='number'||!Number.isFinite(n)||n<min||n>max)throw Error('Confira os valores e percentuais informados.');return n;
}
export function normalize(input){
 if(!input||typeof input!=='object'||Array.isArray(input))throw Error('Dados inválidos.');
 const v=Object.fromEntries(Object.entries(baseBounds).map(([k,[a,b]])=>[k,numeric(input,k,a,b)]));
 let categories=input.categories;
 // Keep compatibility with pre-v3 clients during rollout. New clients supply categories only.
 if(categories===undefined){
  const old=Object.fromEntries(Object.entries(legacyBounds).map(([k,[a,b]])=>[k,numeric(input,k,a,b)]));
  categories=[
   {name:'Comissão',kind:'expense',mode:'percent',value:old.commission,basePercent:old.commissionable},
   {name:'Reserva para compromisso',kind:'expense',mode:'percent',value:old.pension},
   {name:'Doações',kind:'expense',mode:'percent',value:old.tithe},
   {name:'Aporte',kind:'investment',mode:'percent',value:old.contribution},
   {name:'Custos percentuais',kind:'expense',mode:'percent',value:old.operatingPercent},
   {name:'Custos fixos',kind:'expense',mode:'fixed',value:old.fixedCosts}
  ];
 }
 if(!Array.isArray(categories)||categories.length>40)throw Error('Use até 40 categorias.');
 categories=categories.map(c=>{
   if(!c||typeof c!=='object'||Array.isArray(c)||typeof c.name!=='string'||!c.name.trim()||c.name.trim().length>64)throw Error('Informe um nome válido para cada categoria.');
   if(!['expense','investment'].includes(c.kind)||!['percent','fixed'].includes(c.mode))throw Error('Escolha tipo e unidade válidos em cada categoria.');
   const value=numeric(c,'value',0,c.mode==='percent'?100:1e8);
   const basePercent=c.mode==='percent'?(c.basePercent===undefined?100:numeric(c,'basePercent',0,100)):100;
   return {name:c.name.trim(),kind:c.kind,mode:c.mode,value,basePercent};
 });
 return {...v,categories};
}
export function calculate(input){
 const v=normalize(input),daily=v.hours*v.hourly,rate=v.netRate/100;
 const rows=[7,6,5].map(days=>{
   const gross=daily*(365.25/12)*days/7;
   const allocations=v.categories.map(c=>c.mode==='percent'?gross*c.basePercent/100*c.value/100:c.value);
   const contribution=allocations.reduce((sum,x,i)=>sum+(v.categories[i].kind==='investment'?x:0),0);
   const totalAllocated=allocations.reduce((sum,x)=>sum+x,0);
   const remaining=gross-totalAllocated,months=v.target/gross;
   const whole=Math.floor(months),fraction=months-whole,totalContributed=contribution*months;
   let projected=null;
   if(months<=1200){
     const growth=rate===0?whole:Math.expm1(whole*Math.log1p(rate))/rate;
     projected=contribution*growth*(1+rate)**fraction+contribution*fraction;
     if(!Number.isFinite(projected)||Math.abs(projected)>1e15)projected=null;
   }
   const legacy=input.categories===undefined?{commission:allocations[0],pension:allocations[1],tithe:allocations[2],operating:allocations[4]+allocations[5]}:{};
   return {days,gross,allocations,totalAllocated,contribution,remaining,months,totalContributed,projected,interest:projected===null?null:projected-totalContributed,...legacy};
 });
 return {daily,workdays:v.target/daily,categories:v.categories,rows};
}
