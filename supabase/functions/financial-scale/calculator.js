// Pure projection math. Never executes any investment; inputs are hypothetical.
export function calculate(input) {
 const bounds={hours:[0.25,24],hourly:[0.01,100000],target:[1,1e10],commission:[0,100],commissionable:[0,100],pension:[0,100],tithe:[0,100],contribution:[0,100],operatingPercent:[0,100],fixedCosts:[0,1e8],netRate:[-10,10]};
 const v={};
 for(const [name,[min,max]] of Object.entries(bounds)){
   const n=input[name];if(typeof n!=='number'||!Number.isFinite(n)||n<min||n>max)throw Error('Confira os valores e percentuais informados.');
   v[name]=n;
 }
 const daily=v.hours*v.hourly, rate=v.netRate/100;
 const rows=[7,6,5].map(days=>{
   const gross=daily*(365.25/12)*days/7;
   const commission=gross*v.commissionable/100*v.commission/100;
   const pension=gross*v.pension/100,tithe=gross*v.tithe/100,contribution=gross*v.contribution/100,operating=gross*v.operatingPercent/100+v.fixedCosts;
   const remaining=gross-commission-pension-tithe-contribution-operating, months=v.target/gross;
   const whole=Math.floor(months),fraction=months-whole;
   const totalContributed=v.target*v.contribution/100;
   let projected=null;
   if(months<=1200){
     const growth=rate===0?whole:Math.expm1(whole*Math.log1p(rate))/rate;
     projected=contribution*growth*(1+rate)**fraction+contribution*fraction;
     if(!Number.isFinite(projected)||Math.abs(projected)>1e15)projected=null;
   }
   return {days,gross,commission,pension,tithe,contribution,operating,remaining,months,totalContributed,projected,interest:projected===null?null:projected-totalContributed};
 });
 return {daily,workdays:v.target/daily,rows};
}
