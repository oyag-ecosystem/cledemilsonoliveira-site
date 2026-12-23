'use strict';
(()=>{
 const button=document.getElementById('aspaAppCopyLink'),field=document.getElementById('aspaAppCampaignUrl'),status=document.getElementById('aspaAppCopyStatus');
 if(!button||!field)return;
 button.addEventListener('click',async()=>{try{await navigator.clipboard.writeText(field.value);status.textContent='Link copiado.'}catch{field.focus();field.select();status.textContent='Selecione e copie o endereço.'}});
})();
