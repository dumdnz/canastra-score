drop trigger if exists canastra_validate_meld_sequences on canastra_private.card_state;
create trigger canastra_validate_meld_sequences
before update of melds on canastra_private.card_state
for each row execute function canastra_private.enforce_valid_meld_sequences();