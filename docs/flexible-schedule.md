# Agenda flexível Auto Spa

- Expediente 07:00–19:00 (America/Sao_Paulo), início em múltiplos de 10 minutos, último 16:30, 150 minutos por veículo.
- Apenas intervalos efetivamente reservados/bloqueados são excluídos. A lista filtra horários já iniciados. O checkout mantém a trava temporária já existente por até 18 minutos (15 minutos para pagamento, 3 para conciliação); expiração libera o intervalo. Confirmação tardia segue a regra de revisão original.
- IDs legados 0–3 mantêm 07:00, 09:30, 12:00, 14:30. Novos IDs 42–99 = minutos desde meia-noite divididos por 10. Função de conversão centralizada; restrição de exclusão impede sobreposição inclusive entre IDs equivalentes. Não altera reservas/placas históricas.
- Atendimento ocupa 150 minutos a partir do início confirmado na reserva; para mudança de início, remarcar pela gestão antes de iniciar, desde que livre. Pacotes, bônus e voucher usam a mesma restrição. Horários são opções de início, não capacidade simultânea.
- Aplicar `supabase/auto_spa_flexible_schedule.sql` após as migrações anteriores; executar `tests/flexible-schedule-rollback.sql` para verificar sem gravar dados ou cobrar clientes. Ajustar constantes de expediente e duração nas funções e formatação do front-end ao replicar esta versão para outro negócio.
