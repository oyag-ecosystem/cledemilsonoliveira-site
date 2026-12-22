// Pure calculation; server must supply verified, unique eligible payments in chronological order.
export const PLANS = Object.freeze({monthly:{initial:2500,renewal:500},fortnightly:{initial:1250,renewal:250}});
export function calculateGroups(records, kind) {
  if (!['initial','renewal'].includes(kind)) throw new Error('Invalid reward kind');
  const seen = new Set();
  const eligible = [];
  for (const record of records) {
    if (!record.memberId || !record.referrerId || record.memberId === record.referrerId || record.verified !== true || !Object.hasOwn(PLANS,record.plan) || seen.has(record.memberId)) continue;
    seen.add(record.memberId);
    eligible.push(record);
  }
  if (new Set(eligible.map(r=>r.referrerId)).size > 1) throw new Error('Mixed referrers are not allowed');
  const groups = [];
  for(let i=0;i+4<=eligible.length;i+=4) {
    const members=eligible.slice(i,i+4);
    groups.push({memberIds:members.map(x=>x.memberId),amountCents:members.reduce((sum,x)=>sum+PLANS[x.plan][kind],0)});
  }
  return {groups,remaining:eligible.slice(groups.length*4),amountCents:groups.reduce((sum,x)=>sum+x.amountCents,0)};
}
