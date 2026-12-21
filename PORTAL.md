# Espaço Digital — Cledemilson Oliveira

## Escopo

A nova página inicial é o portal pessoal, com identidade preta, azul ciano e tons metálicos. As novas páginas são /auto-spa/, /digital/, /acougueiro/, /educacao/, /projetos/, /comercio/ e /gestao/. O catálogo /loja/ e os endereços legados de cursos, serviços, OYAG e políticas são preservados. Não foi alterado o domínio nem o sistema OYAG.

O portal usa o Supabase já configurado no site, com tabelas isoladas co_portal_*. O contato principal indicado pelo titular e as áreas foram configurados no Supabase, incluindo açougueiro independente (slug escala_prime). Contatos específicos herdam o principal se deixados vazios. Os dados públicos de telefone não são credenciais.

## Gestão

A tela /gestao/ usa o Supabase Auth existente; exige uma conta autorizada por UUID em co_portal_admin. Duas contas confirmadas e autorizadas pelo titular possuem permissões iguais. Cada uma mantém seu próprio login. A interface não possui cadastro público nem permite atribuir permissões. Não existe link à gestão nas páginas públicas ou no sitemap. A rota de gestão não é indexável e os dados são protegidos por autenticação e RLS, não por ocultação do endereço. O token de acesso permanece na memória e é descartado na saída/recarregamento. Nenhuma chave secreta deve estar no frontend.

A estrutura, contatos e ambas as contas autorizadas foram provisionados no projeto compartilhado. O arquivo supabase/portal_schema.sql documenta o esquema; não o reexecute em produção. Para alterar o conjunto de administradores, localizar a conta verificada e gerenciar o UUID no painel administrativo do Supabase. Nunca armazenar senha, e-mail privado, chave de serviço ou banco SQLite neste repositório público. Se não houver conta, o titular deve criá-la por convite no painel do Supabase e definir sua própria senha. Não configurar redirecionamentos ou regras de Auth globalmente sem revisar o impacto no OYAG. Para permitir recuperação de senha pelo portal, incluir somente https://cledemilsonoliveira.com/gestao/ em Authentication > URL Configuration > Redirect URLs, preservando os valores existentes. O fluxo usa PKCE, requer abrir o link no mesmo navegador/dispositivo e só permite alteração na interface após verificar a autorização. O envio depende da configuração de e-mail do projeto compartilhado. A senha Auth é da conta Supabase, não exclusiva de uma aplicação.

O painel gerencia contatos e tarefas privadas. O módulo financeiro e operacional do Auto Spa Oliveira 2.0 **ainda não foi migrado**. O projeto local deve seguir funcionando até a importação validada. Não criar registros de exemplo em produção.

## Migração futura do Auto Spa

1. Abrir a versão atual no computador do titular e auditar schema e testes.
2. Fazer backup SQLite consistente e manter fora do GitHub.
3. Definir tabelas Postgres isoladas e políticas RLS para as contas administrativas autorizadas. Preservar todos os IDs, vínculos e valores em centavos.
4. Implementar operações transacionais de recebimento, estorno, pacote e fechamento, com validação de concorrência e idempotência no servidor.
5. Desenvolver importador local seguro, usar ambiente de teste, comparar totais por data/formato de pagamento, validar créditos e estoque.
6. Alterar a fonte de dados somente após conferência pelo titular. Não sincronizar dois bancos independentes sem plano de conflitos.

## Testes e publicação

Servir o diretório com um servidor HTTP estático. Conferir links e comportamento mobile. Foram verificados os privilégios do papel anônimo e as políticas RLS com uma conta não autorizada e as duas contas autorizadas, usando transação revertida. Testar a entrada real no navegador com cada conta após a publicação.
O domínio permanece definido no arquivo CNAME. A hospedagem existente pode publicar a branch principal automaticamente; a revisão deve ser feita primeiro em branch separada.


## Gestores por área (v5)
A central mantém seis gestores com ledger de caixa separado por área, em centavos, transações imutáveis, estornos vinculados e totais por período. Compare entradas, saídas e resultado de caixa, não lucro contábil. A interface permite cadastrar preços, promoções datadas, galeria de imagem única ou par antes/depois, e editar a apresentação da home e redes sociais. Os rascunhos não são públicos. O bucket de imagens é privado e os visitantes só podem emitir URLs temporárias de imagens publicadas. Revogar uma publicação bloqueia novas URLs; URLs já emitidas expiram em cinco minutos. Os uploads são redimensionados e reencodados no navegador para remover metadados incorporados. Nenhum preço foi criado para outros negócios. Os três preços da Auto Spa foram copiados da página anterior. O caixa começa vazio e não importa automaticamente o SQLite nem integra o catálogo legado da loja, as ordens de serviço ou os pacotes operacionais. Editar preços no portal não gera lançamento financeiro. A alteração de cadastro ou preço não movimenta dinheiro. As tabelas/políticas adicionadas estão nas migrações co_portal_business_workspaces e co_portal_home_promotions_socials. Os textos iniciais de propósito, visão e valores são propostas editáveis. A área administrativa continua protegida por Supabase Auth e RLS.


## Promoções ilustradas (v6)
A imagem é opcional, enviada pelo gestor de cada área e redimensionada no navegador. O bucket co-portal-promotions é privado; visitantes só podem emitir URLs temporárias para artes de promoções publicadas e vigentes. As URLs existentes vencem em cinco minutos. Cadastro sem arte usa imagem ilustrativa do portal; o sistema não inventa promoções. A seção de canais digitais usa os mesmos links configurados no banco e apenas exibe plataformas cadastradas. O esquema aditivo está em supabase/portal_promotion_artwork.sql.

## Jornada institucional OYAG (21/12/2026)
A home preserva os textos, promoções, áreas, contatos e redes editáveis pelo gestor. Uma seção institucional adiciona a missão e os quatro acessos (conhecimento, recursos, mobilidade e liberdade), com links para Academy, Finance, Marketplace, Community e parcerias. A página `/oyag/` apresenta a missão, os caminhos de entrada e mantém o painel demonstrativo e os acessos de conta existentes. Não há novo login, alterações em preços, serviços ou banco de dados. A apresentação usa CSS isolado `portal/institutional.css`. Para atualizar a jornada, confirme os endereços oficiais do núcleo, edite as duas seções e teste navegação no celular e no computador; mantenha os textos operacionais configurados no banco. A reversão é feita por revert do commit desta alteração.
