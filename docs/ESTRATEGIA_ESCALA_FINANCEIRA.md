# Estratégia de Escala Financeira — v1.1

Módulo separado do Auto Spa Club. Disponível para clientes, parceiros e contas de usuário com e-mail confirmado. O administrador usa o simulador sem assinatura e gerencia o acesso dos demais. **A ferramenta simula; não recebe, investe ou custodia recursos de aplicação.** O preço de R$ 19,90 refere-se ao acesso ao software.

## Regras de assinatura e integração
- A solicitação pelo portal é gratuita e não libera recursos pagos. O usuário combina a forma de pagamento com a equipe. Não há cartão recorrente nem cobrança automática nesta versão.
- A equipe confirma o recebimento real de R$ 19,90, informa referência única e forma de pagamento. A confirmação grava o recebimento no caixa da área configurada (nesta instalação: Serviços Digitais) e ativa um mês de acesso.
- Renovar antes do vencimento adiciona um mês ao período restante. Depois do vencimento, conta um mês a partir da confirmação.
- O vencimento é conferido pelo servidor a cada cálculo. Cancelar uma solicitação não apaga o acesso já pago. Repetir o comprovante não gera outra entrada.
- Estornos reais devem ser tratados pela administração financeira e suporte; fluxo integrado de estorno e cobrança automática não foram implementados neste lançamento. Não há dinheiro aplicado pela ferramenta.
- Resultados de simulações não são armazenados. Se a pessoa clicar em **Salvar minhas configurações**, os parâmetros e categorias são armazenados em registro privado vinculado ao usuário. Ela pode apagá-lo. Administradores não têm acesso a essas configurações pelo painel de assinaturas. O servidor valida a sessão e deriva o usuário do token; tabelas e RPC são exclusivamente de serviço, RLS ativo.
- O e-mail de pagamento é visualizado apenas por administrador autorizado. A lista da interface mostra até 200 registros, pendentes primeiro.

## Fórmulas e premissas
- Escalas fixas para comparação: 7 dias por semana, 6×1 e 5×2. Horas/dia e faturamento/hora editáveis.
- Média mensal: horas × valor/hora × (365,25 / 12) × dias/semana / 7.
- Comissão = faturamento × parcela comissionável × percentual da comissão. A regra do Club de 12,5% incide no primeiro pacote elegível; não se supõe que toda receita recorrente gere 12,5%. Informar a parcela ou custo fixo de renovações separadamente.
- Categorias livres: a pessoa pode criar até 40 categorias, renomear ou remover qualquer uma, definir percentual entre 0 e 100% (sobre todo o bruto ou uma parcela selecionada) ou valor mensal fixo não negativo, e marcar a finalidade como despesa/reserva ou aporte para projeção. Não há uma lista obrigatória. Saldo = bruto − soma de todas as categorias; saldos negativos permanecem visíveis. A soma das categorias de aporte é utilizada na projeção. Não constitui apuração de obrigação judicial, fiscal ou contábil.
- Tempo até meta = meta acumulada / faturamento médio mensal. Faturamento não equivale a lucro nem patrimônio.
- Aportes no fim do mês; taxa líquida mensal informada pelo usuário, sem atualização automática de CDI. Último mês proporcional à meta. Sem inflação, variação de faturamento, taxa ou impostos além dos valores informados. Horizonte de cálculo de até 100 anos.
- O administrador pode receber parâmetros predefinidos da configuração privada do banco; usuários comuns começam sem categorias e escolhem as suas. As configurações legadas do administrador são convertidas pela interface, sem alterar valores; as configurações que o usuário salvar passam a prevalecer. Não versionar parâmetros financeiros pessoais.

## Arquivos e responsabilidades
- `portal/financial-scale.js` e `portal/financial-scale.css`: componente visual comum. Monte um elemento `id="financialScale"` com `data-role="member"` ou `data-role="admin"`. A integração atual usa o token do AutoSpaClub ou da Central de Gestão; em outro negócio, substitua somente o adaptador de sessão por seu token de usuário.
- `supabase/functions/financial-scale/index.ts`: API separada, autenticação por consulta ao Supabase Auth. O controle de autorização do banco usa `co_portal_admin` e não metadados editáveis.
- `supabase/functions/financial-scale/calculator.js`: cálculo puro, reutilizável e testável.
- `supabase/financial_scale.sql`, depois `supabase/financial_scale_auth_adapter.sql` e `supabase/financial_scale_private_presets.sql` e `supabase/financial_scale_user_preferences.sql`: estrutura e adaptador seguro da autenticação. Dependem de `co_portal_admin`, `co_portal_contacts`, `co_portal_cash` e Supabase Auth. Não aplicar de novo se já estiverem no banco.
- `tests/financial-scale-calculator.mjs`: Node, sem dependências. `tests/financial-scale-rollback.sql`: testes de integração em transação revertida, com contas isoladas. `tests/financial-scale-preferences-rollback.sql` valida a preservação, exclusão e o isolamento por conta. Não executam pagamentos.

## Replicação para Anjos de Patas ou outro cliente

O repositório completo é a origem do código e pode ser baixado por **Code → Download ZIP** ou clonado. Para uma nova instalação, não copie contas, dados de produção, pagamentos, tokens ou chaves do negócio atual. Este módulo é portátil; o restante da aplicação ainda contém regras específicas de serviços automotivos, portanto a adaptação não é um clone de um clique.

1. Crie um repositório e um projeto Supabase **separados** por negócio (isolamento de dados). Preserve a versão de origem e crie uma branch de adaptação.
2. Prepare o esquema-base do painel: contatos/áreas, administradores, caixa, Auth e RLS. Para reproduzir a instalação atual, obtenha uma exportação **somente do esquema** e compare com as migrações versionadas, usando as ferramentas oficiais do Supabase. Não exporte dados pessoais nem reutilize usuários; não reaplique migrações já incluídas no esquema.
3. Adapte catálogo, capacidade, agenda, pacotes, fidelidade, regras de comissão, imagens, marca, textos, domínio e integração de pagamento ao negócio. Notadamente os módulos `auto-spa-*` não se aplicam diretamente ao banho e tosa.
4. Em `config.js`, configure URL e chave **publicável** do novo Supabase. Atualize CSP, URLs de redirecionamento Auth e domínios de CORS. Configure os segredos no cofre do projeto, nunca no GitHub ou no frontend.
5. Aplique as quatro migrações deste módulo, em ordem, após o esquema-base. Mude a área de caixa inicial `digital` para a slug válida naquele negócio e ajuste a configuração do produto caso necessário. A configuração fica no banco, não em cálculo hardcoded. Defina os presets administrativos apenas em `co_scale_config.admin_defaults` no ambiente privado, sem versionar os valores.
6. Publique a Edge Function `financial-scale` com os dois arquivos e validação de token explícita. Defina `SCALE_ALLOWED_ORIGINS` como a lista separada por vírgulas dos domínios HTTPS autorizados. A função usa os segredos gerenciados do Supabase (chave de serviço nunca enviada ao navegador).
7. Monte o componente no painel e no portal do cliente/parceiro. Adapte a obtenção do token e o reset na saída do usuário. A inicialização atual depende dos scripts de sessão existentes.
8. Crie os administradores autorizados no novo projeto. Execute os testes de matemática, isolamento, assinatura, expiração, caixa, duplicidade e pagamento. Homologue a operação em ambiente de teste antes de atender clientes.
9. Publique no novo domínio, com credenciais próprias para pagamentos. A cobrança automática do módulo e o estorno integrado devem ser adicionados mediante autorização e testes específicos do provedor.

## Próximas versões
- Adaptador de cobrança com confirmação independente no provedor, estorno integrado, cancelamento e renovação automática opcional.
- Configuração visual por negócio e pacote-base de provisionamento automatizado; teste completo da aplicação em uma conta nova.
- Controle de versões e documentação de migrações por produto. Não reutilizar segredos ou IDs de clientes entre instalações.
