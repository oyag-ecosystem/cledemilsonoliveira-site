# Espaço Digital — Cledemilson Oliveira

## Escopo

A nova página inicial é o portal pessoal, com identidade preta, azul ciano e tons metálicos. As novas páginas são /auto-spa/, /digital/, /educacao/, /projetos/, /comercio/ e /gestao/. O catálogo /loja/ e os endereços legados de cursos, serviços, OYAG e políticas são preservados. Não foi alterado o domínio nem o sistema OYAG.

O portal usa o Supabase já configurado no site, com tabelas isoladas co_portal_*. O contato principal indicado pelo titular e seis áreas foram configurados no Supabase. Contatos específicos herdam o principal se deixados vazios. Os dados públicos de telefone não são credenciais.

## Gestão

A tela /gestao/ usa o Supabase Auth existente; exige uma conta autorizada por UUID em co_portal_admin. Duas contas confirmadas e autorizadas pelo titular possuem permissões iguais. Cada uma mantém seu próprio login. A interface não possui cadastro público nem permite atribuir permissões. O token de acesso permanece na memória e é descartado na saída/recarregamento. Nenhuma chave secreta deve estar no frontend.

A estrutura, contatos e ambas as contas autorizadas foram provisionados no projeto compartilhado. O arquivo supabase/portal_schema.sql documenta o esquema; não o reexecute em produção. Para alterar o conjunto de administradores, localizar a conta verificada e gerenciar o UUID no painel administrativo do Supabase. Nunca armazenar senha, e-mail privado, chave de serviço ou banco SQLite neste repositório público. Se não houver conta, o titular deve criá-la por convite no painel do Supabase e definir sua própria senha. Não configurar redirecionamentos ou regras de Auth globalmente sem revisar o impacto no OYAG.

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
