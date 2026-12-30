import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { requireSupabase, supabase } from './lib/supabase'

const STORAGE_KEY = 'canastra-score-session'

const SCORE_META_PREFIX = '__CANASTRA_SCORE_V1__'
const SCORE_FIELDS = [
  { key: 'limpa', label: 'Canastra limpa', points: 200 },
  { key: 'suja', label: 'Canastra suja', points: 100 },
  { key: 'quinhentos', label: 'Canastra de 500', points: 500 },
  { key: 'mil', label: 'Canastra de mil', points: 1000 },
]
function emptyDetails() {
  return { limpa: '0', suja: '0', quinhentos: '0', mil: '0', batida: false, morto: '0', cartas: '0', penalidades: '0' }
}
function totalDetails(details) {
  return SCORE_FIELDS.reduce((sum, field) => sum + Number(details[field.key] || 0) * field.points, 0)
    + (details.batida ? 100 : 0) + Number(details.morto || 0)
    + Number(details.cartas || 0) + Number(details.penalidades || 0)
}
function encodeRoundNote(one, two, note) {
  return SCORE_META_PREFIX + JSON.stringify({ one, two, note })
}
function decodeRoundNote(value) {
  if (typeof value !== 'string' || !value.startsWith(SCORE_META_PREFIX)) return null
  try { return JSON.parse(value.slice(SCORE_META_PREFIX.length)) } catch { return null }
}
function displayRoundNote(value) {
  const data = decodeRoundNote(value)
  return data ? data.note : value
}

function randomToken(bytes = 32) {
  const data = new Uint8Array(bytes)
  crypto.getRandomValues(data)
  return Array.from(data, (value) => value.toString(16).padStart(2, '0')).join('')
}

function randomInviteCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
  const bytes = new Uint8Array(8)
  crypto.getRandomValues(bytes)
  return Array.from(bytes, (value) => alphabet[value % alphabet.length]).join('')
}

function readSession() {
  try {
    return JSON.parse(localStorage.getItem(STORAGE_KEY) || 'null')
  } catch {
    return null
  }
}

function saveSession(session) {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(session))
}

function totalsFor(rounds = []) {
  return rounds.reduce((totals, round) => ({
    one: totals.one + Number(round.player_one_score || 0),
    two: totals.two + Number(round.player_two_score || 0),
  }), { one: 0, two: 0 })
}

function getWinner(game) {
  const totals = totalsFor(game.rounds)
  if (totals.one >= game.target_score || totals.two >= game.target_score) {
    // A tied score at the target is not a winner; the next card round is the tiebreaker.
    if (totals.one === totals.two) return null
    return totals.one > totals.two ? game.player_one_name : game.player_two_name
  }
  return null
}

const DEMO_CARD_STATE = {
  started: true, turn_player: 1, my_player: 1, phase: 'discard',
  stock_count: 64, opponent_hand_count: 11, my_dead_count: 11, my_dead_taken: false,
  discard_pile: [{ id: 'demo-discard', rank: '7', suit: 'hearts' }],
  my_hand: [
    { id: 'd1', rank: 'A', suit: 'spades' }, { id: 'd2', rank: 'A', suit: 'hearts' },
    { id: 'd3', rank: 'A', suit: 'clubs' }, { id: 'd4', rank: 'K', suit: 'diamonds' },
    { id: 'd5', rank: 'Q', suit: 'spades' }, { id: 'd6', rank: 'J', suit: 'hearts' },
    { id: 'd7', rank: '10', suit: 'clubs' }, { id: 'd8', rank: '9', suit: 'diamonds' },
    { id: 'd9', rank: '8', suit: 'spades' }, { id: 'd10', rank: '2', suit: 'clubs' },
    { id: 'd11', rank: 'JOKER', suit: 'joker' },
  ],
  my_melds: [{ id: 'demo-meld', cards: [
    { id: 'm1', rank: '9', suit: 'hearts' }, { id: 'm2', rank: '9', suit: 'clubs' },
    { id: 'm3', rank: '9', suit: 'spades' },
  ] }],
  opponent_melds: [{ id: 'demo-opponent-meld', cards: [
    { id: 'o1', rank: 'K', suit: 'hearts' }, { id: 'o2', rank: 'K', suit: 'clubs' },
    { id: 'o3', rank: 'K', suit: 'spades' },
  ] }],
}

function App() {
  const [session, setSession] = useState(readSession)
  const [game, setGame] = useState(null)
  const [screen, setScreen] = useState(session ? 'loading' : 'home')
  const [playerName, setPlayerName] = useState('')
  const [inviteCode, setInviteCode] = useState(new URLSearchParams(location.search).get('code') || '')
  const [detailsOne, setDetailsOne] = useState(emptyDetails)
  const [detailsTwo, setDetailsTwo] = useState(emptyDetails)
  const [showHistory, setShowHistory] = useState(false)
  const [note, setNote] = useState('')
  const [editingRound, setEditingRound] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [copied, setCopied] = useState(false)
  const [cardState, setCardState] = useState(null)
  const [selectedCards, setSelectedCards] = useState([])
  const [handOrder, setHandOrder] = useState([])
  const dragCardRef = useRef(null)
  const meldDragRef = useRef(null)
  const suppressHandClickRef = useRef(false)
  const [cardBusy, setCardBusy] = useState(false)
  const [showCards, setShowCards] = useState(false)
  const [menuOpen, setMenuOpen] = useState(false)
  const [previewCards, setPreviewCards] = useState(false)
  const visibleCardState = previewCards ? DEMO_CARD_STATE : cardState
  const orderedHand = useMemo(() => {
    const hand = visibleCardState?.my_hand || []
    const byId = new Map(hand.map((card) => [card.id, card]))
    const ordered = handOrder.map((id) => byId.get(id)).filter(Boolean)
    const used = new Set(ordered.map((card) => card.id))
    return [...ordered, ...hand.filter((card) => !used.has(card.id))]
  }, [visibleCardState, handOrder])
  function getOrderedMeldCards(meld) {
    // The backend persists both automatic and manual order.
    return meld.cards || []
  }
  function beginMeldCardDrag(event, meldId, cardId) {
    if (event.button !== undefined && event.button !== 0) return
    meldDragRef.current = { meldId, cardId, x: event.clientX, y: event.clientY }
    event.currentTarget.setPointerCapture?.(event.pointerId)
  }
  async function finishMeldCardDrag(event) {
    const drag = meldDragRef.current
    meldDragRef.current = null
    if (!drag || previewCards || !session || cardBusy) return
    const dx = event.clientX - drag.x
    const dy = event.clientY - drag.y
    if (Math.hypot(dx, dy) < 12 || Math.abs(dx) < Math.abs(dy)) return

    const meld = (visibleCardState?.my_melds || []).find((item) => item.id === drag.meldId)
    if (!meld) return
    const ids = getOrderedMeldCards(meld).map((card) => card.id)
    const from = ids.indexOf(drag.cardId)
    if (from < 0) return

    const row = Array.from(document.querySelectorAll('[data-meld-row]'))
      .find((element) => element.dataset.meldRow === drag.meldId)
    const cardElements = Array.from(row?.querySelectorAll('[data-meld-card-id]') || [])
    let insertAt = ids.length
    for (let index = 0; index < cardElements.length; index += 1) {
      const rect = cardElements[index].getBoundingClientRect()
      const midpoint = rect.left + rect.width / 2
      if (event.clientX < midpoint) {
        insertAt = index
        break
      }
      if (event.clientX <= rect.right) {
        insertAt = index + 1
        break
      }
    }
    if (from < insertAt) insertAt -= 1
    const [moved] = ids.splice(from, 1)
    ids.splice(Math.max(0, Math.min(insertAt, ids.length)), 0, moved)
    if (ids.every((id, index) => id === getOrderedMeldCards(meld)[index]?.id)) return

    setCardBusy(true)
    setError('')
    try {
      const { data, error: rpcError } = await requireSupabase().rpc('canastra_reorder_meld', {
        p_game_id: session.gameId,
        p_player_token: session.token,
        p_meld_id: drag.meldId,
        p_card_ids: ids,
      })
      if (rpcError) throw rpcError
      setCardState(data)
    } catch (err) {
      setError(err.message || 'A ordem precisa respeitar uma sequência válida.')
      await refreshCardState().catch(() => {})
    } finally {
      setCardBusy(false)
    }
  }
  function beginHandDrag(event, cardId) {
    if (event.button !== undefined && event.button !== 0) return
    dragCardRef.current = { cardId, x: event.clientX, y: event.clientY }
  }
  function finishHandDrag(event) {
    const drag = dragCardRef.current
    dragCardRef.current = null
    if (!drag) return
    const deltaX = event.clientX - drag.x
    const deltaY = event.clientY - drag.y
    if (Math.hypot(deltaX, deltaY) < 18) return

    if (Math.abs(deltaX) > Math.abs(deltaY) * 1.2) {
      const direction = deltaX > 0 ? 1 : -1
      setHandOrder(() => {
        const ids = orderedHand.map((card) => card.id)
        const from = ids.indexOf(drag.cardId)
        const to = from + direction
        if (from < 0 || to < 0 || to >= ids.length) return ids
        ;[ids[from], ids[to]] = [ids[to], ids[from]]
        return ids
      })
    }
    suppressHandClickRef.current = true
    window.setTimeout(() => { suppressHandClickRef.current = false }, 250)
  }

  const totals = useMemo(() => totalsFor(game?.rounds), [game])
  const winner = game ? getWinner(game) : null
  const tiedAtTarget = Boolean(game && totals.one === totals.two && totals.one >= game.target_score)
  const myDetails = game?.is_player_one ? detailsOne : detailsTwo
  const setMyDetails = game?.is_player_one ? setDetailsOne : setDetailsTwo
  const myName = game?.is_player_one ? game.player_one_name : game?.player_two_name
  const pendingRound = game?.rounds?.find((round) => !round.player_one_submitted || !round.player_two_submitted)
  const myRoundSubmitted = pendingRound ? (game.is_player_one ? pendingRound.player_one_submitted : pendingRound.player_two_submitted) : false

  const refreshCardState = useCallback(async (activeSession = session) => {
    if (!activeSession || !supabase) return
    const { data, error: requestError } = await supabase.rpc('canastra_get_card_state', {
      p_game_id: activeSession.gameId, p_player_token: activeSession.token,
    })
    if (requestError) throw requestError
    setCardState(data)
  }, [session])

  const refreshGame = useCallback(async (activeSession = session) => {
    if (!activeSession || !supabase) return
    const { data, error: requestError } = await supabase.rpc('canastra_get_game', {
      p_game_id: activeSession.gameId,
      p_player_token: activeSession.token,
    })
    if (requestError) throw requestError
    setGame(data)
    setScreen('game')
  }, [session])

  useEffect(() => {
    if (!session || !supabase) {
      if (!session) setScreen('home')
      return
    }
    let alive = true
    refreshGame(session).catch((err) => {
      if (!alive) return
      setError(err.message || 'Não foi possível recuperar a partida.')
      setScreen('home')
    })
    return () => { alive = false }
  }, [])

  useEffect(() => {
    if (!session || !supabase || screen !== 'game') return
    let active = true
    const refreshBoth = () => {
      if (!active) return
      refreshGame(session).catch(() => {})
      refreshCardState(session).catch(() => {})
    }
    const channel = supabase
      .channel(`canastra:${session.gameId}`, { config: { private: false } })
      .on('broadcast', { event: 'game_updated' }, refreshBoth)
      .subscribe((status) => {
        if (status === 'SUBSCRIBED' || status === 'CHANNEL_ERROR' || status === 'TIMED_OUT' || status === 'CLOSED') {
          refreshBoth()
        }
      })
    // Recovery path for missed broadcasts and mobile background/resume.
    const recoveryInterval = window.setInterval(refreshBoth, 15000)
    const onVisibilityChange = () => {
      if (document.visibilityState === 'visible') refreshBoth()
    }
    document.addEventListener('visibilitychange', onVisibilityChange)
    return () => {
      active = false
      window.clearInterval(recoveryInterval)
      document.removeEventListener('visibilitychange', onVisibilityChange)
      supabase.removeChannel(channel)
    }
  }, [session, screen, refreshGame, refreshCardState])

  async function createGame(event) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const client = requireSupabase()
      const token = randomToken()
      const code = randomInviteCode()
      const { data, error: rpcError } = await client.rpc('canastra_create_game', {
        p_player_name: playerName.trim(),
        p_player_token: token,
        p_invite_code: code,
      })
      if (rpcError) throw rpcError
      const nextSession = { gameId: data.game_id, token, inviteCode: code }
      saveSession(nextSession)
      setSession(nextSession)
      await refreshGame(nextSession)
    } catch (err) {
      setError(err.message || 'Não foi possível criar a partida.')
    } finally {
      setBusy(false)
    }
  }

  async function joinGame(event) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const client = requireSupabase()
      const token = randomToken()
      const code = inviteCode.trim().toUpperCase().replace(/[^A-Z0-9]/g, '')
      const { data, error: rpcError } = await client.rpc('canastra_join_game', {
        p_invite_code: code,
        p_player_name: playerName.trim(),
        p_player_token: token,
      })
      if (rpcError) throw rpcError
      const nextSession = { gameId: data.game_id, token, inviteCode: code }
      saveSession(nextSession)
      setSession(nextSession)
      await refreshGame(nextSession)
      history.replaceState({}, '', location.pathname)
    } catch (err) {
      setError(err.message || 'Não foi possível entrar na partida.')
    } finally {
      setBusy(false)
    }
  }

  useEffect(() => {
    if (session && screen === 'game') refreshCardState(session).catch(() => {})
  }, [session, screen, refreshCardState])

  async function startNextCardRound() {
    setCardBusy(true); setError('')
    try {
      const { data, error: rpcError } = await requireSupabase().rpc('canastra_start_next_card_round', {
        p_game_id: session.gameId, p_player_token: session.token,
      })
      if (rpcError) throw rpcError
      setCardState(data); setSelectedCards([])
      await refreshGame()
    } catch (err) { setError(err.message || 'Não foi possível iniciar a próxima rodada.') }
    finally { setCardBusy(false) }
  }

  async function startCards() {
    setCardBusy(true); setError('')
    try {
      const { data, error: rpcError } = await requireSupabase().rpc('canastra_start_card_game', {
        p_game_id: session.gameId, p_player_token: session.token,
      })
      if (rpcError) throw rpcError
      setCardState(data); setShowCards(true); setSelectedCards([])
    } catch (err) { setError(err.message || 'Não foi possível iniciar o jogo de cartas.') }
    finally { setCardBusy(false) }
  }

  async function cardAction(action, ids = []) {
    setCardBusy(true); setError('')
    try {
      const { data, error: rpcError } = await requireSupabase().rpc('canastra_card_action', {
        p_game_id: session.gameId, p_player_token: session.token, p_action: action, p_card_ids: ids,
      })
      if (rpcError) throw rpcError
      setCardState(data); setSelectedCards([])
      if (data?.status === 'finished' || data?.phase === 'finished' || data?.round_result) await refreshGame()
    } catch (err) { setError(err.message || 'Não foi possível executar a jogada.') }
    finally { setCardBusy(false) }
  }

  async function endEmptyStock() {
    setCardBusy(true); setError('')
    try {
      const { data, error: rpcError } = await requireSupabase().rpc('canastra_end_empty_stock', {
        p_game_id: session.gameId, p_player_token: session.token,
      })
      if (rpcError) throw rpcError
      setCardState(data); setSelectedCards([])
      await refreshGame()
    } catch (err) { setError(err.message || 'Não foi possível encerrar a rodada.') }
    finally { setCardBusy(false) }
  }

  async function addToMeld(meldId) {
    setCardBusy(true); setError('')
    try {
      const { data, error: rpcError } = await requireSupabase().rpc('canastra_add_to_meld', {
        p_game_id: session.gameId, p_player_token: session.token, p_meld_id: meldId, p_card_ids: selectedCards,
      })
      if (rpcError) throw rpcError
      setCardState(data); setSelectedCards([])
    } catch (err) { setError(err.message || 'Não foi possível acrescentar as cartas.') }
    finally { setCardBusy(false) }
  }

  async function saveRound(event) {
    event.preventDefault()
    const score = totalDetails(myDetails)
    if (!Number.isSafeInteger(score)) { setError('Confira os valores informados.'); return }
    setBusy(true); setError('')
    try {
      const { error: rpcError } = await requireSupabase().rpc('canastra_submit_player_round', {
        p_game_id: session.gameId, p_player_token: session.token, p_score: score,
        p_details: Object.fromEntries(Object.entries(myDetails).map(([key, value]) => [key, key === 'batida' ? value : Number(value || 0)])),
        p_note: note.trim() || null, p_round_id: editingRound?.id || null,
      })
      if (rpcError) throw rpcError
      setDetailsOne(emptyDetails()); setDetailsTwo(emptyDetails()); setNote(''); setEditingRound(null)
      await refreshGame()
    } catch (err) { setError(err.message || 'Não foi possível salvar a pontuação.') }
    finally { setBusy(false) }
  }

  function editRound(round) {
    setEditingRound(round)
    const details = game.is_player_one ? round.player_one_details : round.player_two_details
    const legacy = decodeRoundNote(round.note)
    const oldDetails = legacy ? (game.is_player_one ? legacy.one : legacy.two) : null
    const saved = details && Object.keys(details).length ? details : oldDetails
    setMyDetails({ ...emptyDetails(), ...(saved || { cartas: String(game.is_player_one ? round.player_one_score : round.player_two_score) }) })
    setNote(displayRoundNote(round.note) || '')
    setShowHistory(false)
  }
  async function deleteRound(round) {
    if (!window.confirm(`Excluir a rodada ${round.round_number}?`)) return
    setBusy(true)
    setError('')
    try {
      const { error: rpcError } = await requireSupabase().rpc('canastra_delete_round', {
        p_game_id: session.gameId,
        p_player_token: session.token,
        p_round_id: round.id,
      })
      if (rpcError) throw rpcError
      await refreshGame()
    } catch (err) {
      setError(err.message || 'Não foi possível excluir a rodada.')
    } finally {
      setBusy(false)
    }
  }

  async function shareInvite() {
    const link = `${location.origin}${location.pathname}?code=${session.inviteCode}`
    try {
      if (navigator.share) {
        await navigator.share({ title: 'Partida de Canastra', text: 'Entre na nossa partida de Canastra:', url: link })
      } else {
        await navigator.clipboard.writeText(link)
        setCopied(true)
        setTimeout(() => setCopied(false), 1800)
      }
    } catch (err) {
      if (err.name !== 'AbortError') {
        try {
          await navigator.clipboard.writeText(link)
          setCopied(true)
          setTimeout(() => setCopied(false), 1800)
        } catch {
          setError('Não foi possível compartilhar o convite neste navegador.')
        }
      }
    }
  }

  function leaveGame() {
    if (!window.confirm('Sair desta partida neste celular? A partida continuará salva.')) return
    localStorage.removeItem(STORAGE_KEY)
    setSession(null)
    setGame(null)
    setScreen('home')
    setError('')
  }

  if (screen === 'loading') {
    return <main className="shell centered"><header className="brand"><span className="brand-mark">C</span><span>CANASTRA</span></header><div className="loader" /><p>Carregando partida...</p></main>
  }

  if (screen !== 'game' || !game) {
    return (
      <main className="shell home">
        <header className="brand"><span className="brand-mark">C</span><span>CANASTRA</span></header>
        <section className="intro">
          <p className="eyebrow">PLACAR COMPARTILHADO</p>
          <h1>Uma partida.<br />Dois celulares.</h1>
          <p className="muted">Registre as rodadas e acompanhe a pontuação em conjunto.</p>
        </section>
        <div className="home-card">
          <form onSubmit={createGame} className="form-stack">
            <label>Seu nome</label>
            <input value={playerName} onChange={(e) => setPlayerName(e.target.value)} maxLength={32} placeholder="Digite seu nome" required />
            <button className="primary" disabled={busy || !playerName.trim()} type="submit">{busy ? 'Criando...' : 'Criar partida'}</button>
          </form>
          <div className="or"><span>OU ENTRE EM UMA PARTIDA</span></div>
          <form onSubmit={joinGame} className="form-stack">
            <label>Código do convite</label>
            <input value={inviteCode} onChange={(e) => setInviteCode(e.target.value.toUpperCase())} maxLength={8} placeholder="Ex.: 8KQ4M2PX" autoCapitalize="characters" required />
            <button className="secondary" disabled={busy || !playerName.trim() || inviteCode.trim().length < 8} type="submit">Entrar na partida</button>
          </form>
          <p className="hint">Use o mesmo nome informado acima para entrar na partida como segundo jogador.</p>
        </div>
        {error && <p className="error">{error}</p>}
        {!supabase && <p className="error">Configuração de conexão pendente.</p>}
      </main>
    )
  }

  return (
    <main className={"shell game-shell" + (showCards ? " cards-screen" : "")}>
      <header className="game-header">
        <div className="brand">
          <button className="menu-trigger menu-trigger-icon brand-mark" type="button" aria-expanded={menuOpen} aria-label="Abrir menu da partida" onClick={() => setMenuOpen(true)}>C</button>
          <span>CANASTRA</span>
        </div>
        <button className="text-button" onClick={leaveGame}>Sair</button>
      </header>

      {!showCards && (
      <section className="scoreboard">
        <div className="score-meta"><span>PARTIDA ATÉ 3.000</span><span>RODADA {pendingRound ? pendingRound.round_number : game.rounds.length + 1}</span></div>
        <div className="players">
          <div className="player-score">
            <span className="player-label">{game.player_one_name}</span>
            <strong>{totals.one.toLocaleString('pt-BR')}</strong>
            <span className="score-caption">PONTOS</span>
          </div>
          <div className="versus">×</div>
          <div className="player-score">
            <span className="player-label">{game.player_two_name || 'Aguardando...'}</span>
            <strong>{totals.two.toLocaleString('pt-BR')}</strong>
            <span className="score-caption">PONTOS</span>
          </div>
        </div>
        <div className="progress-track">
          <span style={{ width: `${Math.min(100, totals.one / 3000 * 100)}%` }} />
          <span style={{ width: `${Math.min(100, totals.two / 3000 * 100)}%` }} />
        </div>
        {winner && <div className="winner">Vencedor: {winner}</div>}
        {tiedAtTarget && <div className="winner">Empate · próxima rodada decide</div>}
        {!showCards && !game.player_two_name && (
          <div className="invite-panel">
            <p>Convide o segundo jogador para começar.</p>
            <strong>{session.inviteCode}</strong>
            <button className="secondary" onClick={shareInvite}>{copied ? 'Link copiado' : 'Compartilhar convite'}</button>
          </div>
        )}
      </section>
      )}

      {menuOpen && (
        <div className="sidebar-backdrop" onClick={() => setMenuOpen(false)}>
          <aside className="game-sidebar" role="dialog" aria-modal="true" aria-label="Menu da partida" onClick={(event) => event.stopPropagation()}>
            <div className="sidebar-heading">
              <div className="brand sidebar-brand"><span className="brand-mark">C</span><div><span className="eyebrow">CANASTRA</span><h2>Menu da partida</h2></div></div>
              <button type="button" className="sidebar-close" aria-label="Fechar menu" onClick={() => setMenuOpen(false)}>×</button>
            </div>
            <div className="sidebar-nav">
              <button className={!showCards ? 'active' : ''} onClick={() => { setShowCards(false); setPreviewCards(false); setMenuOpen(false) }}><span>Placar</span><small>Registrar e acompanhar pontos</small></button>
              <button className={showCards ? 'active' : ''} onClick={() => { setShowCards(true); setMenuOpen(false) }}><span>Mesa de cartas</span><small>Continuar a partida de canastra</small></button>
              <button className={showHistory ? 'active' : ''} onClick={() => { setShowHistory((v) => !v); setMenuOpen(false) }}><span>{showHistory ? 'Fechar histórico' : 'Histórico'}</span><small>Consultar rodadas anteriores</small></button>
              {!previewCards && visibleCardState?.round_result && !winner && <button disabled={cardBusy} onClick={() => { setMenuOpen(false); startNextCardRound() }}><span>Nova rodada</span><small>Distribuir as próximas cartas</small></button>}
              <button onClick={() => { setMenuOpen(false); shareInvite() }}><span>Compartilhar convite</span><small>Enviar o link para outro jogador</small></button>
              {previewCards && <button onClick={() => { setPreviewCards(false); setSelectedCards([]); setMenuOpen(false) }}><span>Sair da demonstração</span><small>Voltar à partida real</small></button>}
            </div>
            <div className="sidebar-footer"><button type="button" onClick={leaveGame}>Sair desta partida</button></div>
          </aside>
        </div>
      )}

      {showCards ? (
        <section className={'cards-table' + (previewCards ? ' demo-mode' : '')}>
          {!game.player_two_name && !previewCards ? (
            <div className="cards-start"><h2>Aguardando o segundo jogador</h2><p>Você pode visualizar a mesa antes de convidar alguém.</p><button className="primary" onClick={() => { setPreviewCards(true); setSelectedCards([]) }}>Visualizar mesa de demonstração</button></div>
          ) : !(previewCards ? DEMO_CARD_STATE : cardState)?.started ? (
            <div className="cards-start">
              <p className="eyebrow">PARTIDA DE CARTAS</p>
              <h2>Começar a canastra</h2>
              <button className="primary" disabled={cardBusy} onClick={startCards}>{cardBusy ? 'Preparando...' : 'Distribuir cartas'}</button>
            </div>
          ) : (
            <>
              <div className="cards-status">{previewCards && <span className="demo-label">DEMONSTRAÇÃO · JOGADAS DESATIVADAS</span>}
                <div><span>VEZ DE</span><strong>{visibleCardState.turn_player === visibleCardState.my_player ? 'Você' : (visibleCardState.my_player === 1 ? game.player_two_name : game.player_one_name)}</strong></div>
                <div><span>MONTE</span><strong>{visibleCardState.stock_count}</strong></div>
                <div><span>ADVERSÁRIO</span><strong>{visibleCardState.opponent_hand_count} cartas</strong></div>
                <div><span>MORTO</span><strong>{visibleCardState.my_dead_taken ? 'Pegou' : `${visibleCardState.my_dead_count || 11} cartas`}</strong></div>
              </div>
              <div className="table-zones">
                <button className="pile" disabled={previewCards || cardBusy || visibleCardState.turn_player !== visibleCardState.my_player || visibleCardState.phase !== 'draw' || visibleCardState.stock_count===0} onClick={() => !previewCards && cardAction('draw_stock')}><span className="card-back">C</span><small>COMPRAR · {visibleCardState.stock_count}</small></button>
                <div className="pile">{visibleCardState.discard_pile?.length ? <PlayingCard card={visibleCardState.discard_pile[visibleCardState.discard_pile.length - 1]} /> : <div className="empty-pile">Lixo vazio</div>}<small>LIXO · {visibleCardState.discard_pile?.length || 0}</small></div>
                <button className="secondary take-discard" disabled={previewCards || cardBusy || visibleCardState.turn_player !== visibleCardState.my_player || visibleCardState.phase !== 'draw'} onClick={() => !previewCards && cardAction('take_discard')}>Recolher lixo inteiro</button>
                {!previewCards && visibleCardState.stock_count===0 && visibleCardState.phase==='draw' && (
                  <button className="secondary empty-stock-end" disabled={cardBusy || visibleCardState.turn_player !== visibleCardState.my_player} onClick={endEmptyStock}>Encerrar rodada</button>
                )}
              </div>
              {visibleCardState.must_lay_discard_meld && (
                <p className="required-meld-notice">Você precisa baixar uma sequência válida usando a carta destacada na sua mão antes de continuar.</p>
              )}
              <div className="opponent-hand-row" aria-label="Cartas ocultas do adversário">
                <div className="opponent-seat"><span className="seat-dot"></span><strong>{visibleCardState.my_player === 1 ? game.player_two_name : game.player_one_name}</strong><small>{visibleCardState.opponent_hand_count} cartas</small></div>
                <div className="opponent-card-fan">
                  {Array.from({ length: Math.min(visibleCardState.opponent_hand_count || 0, 11) }, (_, index) => <span className="opponent-card-back" key={index}></span>)}
                </div>
              </div>
              <section className="my-melds-strip opponent-melds-strip" aria-label="Jogos baixados do adversário">
                <div className="meld-head"><strong>Jogos baixados do adversário</strong><span>{visibleCardState.opponent_melds?.length || 0}</span></div>
                {visibleCardState.opponent_melds?.length ? (
                  <div className="my-melds-list">
                    {visibleCardState.opponent_melds.map((meld) => (
                      <div className="my-meld-mini" key={meld.id}>
                        <div className="meld-row">{getOrderedMeldCards(meld).map((card) => <PlayingCard key={card.id} card={card} small />)}</div>
                      </div>
                    ))}
                  </div>
                ) : <p className="empty-my-melds">O adversário ainda não baixou jogos.</p>}
              </section>
              <section className="my-melds-strip" aria-label="Seus jogos baixados">
                <div className="meld-head"><strong>Seus jogos baixados</strong><span>{visibleCardState.my_melds?.length || 0}</span></div>
                {visibleCardState.my_melds?.length ? (
                  <div className="my-melds-list">
                    {visibleCardState.my_melds.map((meld) => (
                      <div className="my-meld-mini" key={meld.id}>
                        <div className="meld-row" data-meld-row={meld.id}>{getOrderedMeldCards(meld).map((card) => <button key={card.id} data-meld-card-id={card.id} type="button" className="meld-card-arrange" disabled={previewCards || cardBusy} aria-label={'Mover ' + card.rank + ' de ' + card.suit + ' na sequência'} onPointerDown={(event) => beginMeldCardDrag(event, meld.id, card.id)} onPointerUp={finishMeldCardDrag} onPointerCancel={() => { meldDragRef.current = null }}><PlayingCard card={card} small /></button>)}</div>
                        <button className="meld-add" disabled={previewCards || cardBusy || visibleCardState.turn_player !== visibleCardState.my_player || visibleCardState.phase !== 'discard' || selectedCards.length===0} onClick={() => !previewCards && addToMeld(meld.id)}>Adicionar</button>
                      </div>
                    ))}
                  </div>
                ) : <p className="empty-my-melds">Nenhum jogo baixado ainda.</p>}
              </section>
              <div className="hand-area">
                <div className="meld-head hand-heading"><strong>Sua mão</strong><span>{selectedCards.length ? `${selectedCards.length} selecionadas · ` : ''}${visibleCardState.my_hand?.length || 0} cartas</span></div>
                <div className="hand-fan" aria-label="Sua mão de cartas">{orderedHand.map((card, index) => { const center = (orderedHand.length - 1) / 2; const step = Math.min(22, Math.max(11, (window.innerWidth - 76) / Math.max(1, orderedHand.length - 1))); const offset = (index - center) * step; const rotation = (index - center) * Math.min(3.2, 34 / Math.max(1, orderedHand.length - 1)); return <button key={card.id} data-hand-card={card.id} type="button" aria-pressed={selectedCards.includes(card.id)} aria-label={`${card.rank} de ${card.suit}${selectedCards.includes(card.id) ? ', selecionada' : ''}`} className={['hand-card', selectedCards.includes(card.id) ? 'selected' : '', visibleCardState.required_meld_card_id === card.id ? 'required-meld-card' : ''].filter(Boolean).join(' ')} style={{ left: `calc(50% + ${offset}px)`, zIndex: selectedCards.includes(card.id) ? 100 : index + 1, transform: `translateX(-50%) rotate(${rotation}deg) translateY(${-Math.abs(index - center) * 1.2}px)` }} onPointerDown={(event) => beginHandDrag(event, card.id)} onPointerUp={finishHandDrag} onPointerCancel={() => { dragCardRef.current = null }} onClick={() => { if (suppressHandClickRef.current) return; if (!previewCards) setSelectedCards((old) => old.includes(card.id) ? old.filter((id) => id !== card.id) : [...old, card.id]) }}><PlayingCard card={card} /></button> })}</div>
                <div className="card-actions">
                  <button className="secondary" disabled={previewCards || cardBusy || visibleCardState.turn_player !== visibleCardState.my_player || visibleCardState.phase !== 'discard' || selectedCards.length < 3} onClick={() => !previewCards && cardAction('lay_meld', selectedCards)} aria-label="Baixar jogo" title="Baixar jogo">↓</button>
                  <button className="primary" disabled={previewCards || cardBusy || visibleCardState.turn_player !== visibleCardState.my_player || visibleCardState.phase !== 'discard' || selectedCards.length !== 1} onClick={() => !previewCards && cardAction('discard', selectedCards)} aria-label="Descartar" title="Descartar">×</button>
                </div>
              </div>
            </>
          )}
        </section>
      ) : game.player_two_name ? <section className="entry-card">
        <div className="section-heading">
          <div><p className="eyebrow">NOVA RODADA</p><h2>{editingRound ? `Editar rodada ${editingRound.round_number}` : 'Lançar pontuação'}</h2></div>
          {editingRound && <button className="text-button" onClick={() => { setEditingRound(null); setDetailsOne(emptyDetails()); setDetailsTwo(emptyDetails()); setNote('') }}>Cancelar</button>}
        </div>
        <form onSubmit={saveRound} className="form-stack">
          {game.is_player_one && (
          <div className="class-player">
            <div className="class-player-heading"><strong>{game.player_one_name}</strong><span>Total da rodada</span><b>{totalDetails(detailsOne).toLocaleString('pt-BR')}</b></div>
            <div className="class-grid">
              {SCORE_FIELDS.map((field) => <label key={field.key}>{field.label} · {field.points} pts<input type="number" min="0" step="1" value={detailsOne[field.key]} onChange={(e) => setDetailsOne((old) => ({ ...old, [field.key]: e.target.value }))} /></label>)}
            </div>
            <label className="check-line"><input type="checkbox" checked={detailsOne.batida} onChange={(e) => setDetailsOne((old) => ({ ...old, batida: e.target.checked }))} /> Batida (+100)</label>
            <label>Morto <select value={detailsOne.morto} onChange={(e) => setDetailsOne((old) => ({ ...old, morto: e.target.value }))}><option value="0">Pegou o morto (0)</option><option value="-100">Não pegou o morto (-100)</option></select></label>
            <div className="class-grid">
              <label>Cartas (saldo +/-)<input type="number" step="1" value={detailsOne.cartas} onChange={(e) => setDetailsOne((old) => ({ ...old, cartas: e.target.value }))} /></label>
              <label>Penalidades (+/-)<input type="number" step="1" value={detailsOne.penalidades} onChange={(e) => setDetailsOne((old) => ({ ...old, penalidades: e.target.value }))} /></label>
            </div>
          </div>
          )}
          {!game.is_player_one && (
          <div className="class-player">
            <div className="class-player-heading"><strong>{game.player_two_name || 'Jogador 2'}</strong><span>Total da rodada</span><b>{totalDetails(detailsTwo).toLocaleString('pt-BR')}</b></div>
            <div className="class-grid">
              {SCORE_FIELDS.map((field) => <label key={field.key}>{field.label} · {field.points} pts<input type="number" min="0" step="1" value={detailsTwo[field.key]} onChange={(e) => setDetailsTwo((old) => ({ ...old, [field.key]: e.target.value }))} /></label>)}
            </div>
            <label className="check-line"><input type="checkbox" checked={detailsTwo.batida} onChange={(e) => setDetailsTwo((old) => ({ ...old, batida: e.target.checked }))} /> Batida (+100)</label>
            <label>Morto <select value={detailsTwo.morto} onChange={(e) => setDetailsTwo((old) => ({ ...old, morto: e.target.value }))}><option value="0">Pegou o morto (0)</option><option value="-100">Não pegou o morto (-100)</option></select></label>
            <div className="class-grid">
              <label>Cartas (saldo +/-)<input type="number" step="1" value={detailsTwo.cartas} onChange={(e) => setDetailsTwo((old) => ({ ...old, cartas: e.target.value }))} /></label>
              <label>Penalidades (+/-)<input type="number" step="1" value={detailsTwo.penalidades} onChange={(e) => setDetailsTwo((old) => ({ ...old, penalidades: e.target.value }))} /></label>
            </div>
          </div>
          )}
          <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={100} placeholder="Observação (opcional)" />
          <button className="primary" type="submit" disabled={busy || !game.player_two_name || (!!pendingRound && myRoundSubmitted && !editingRound)}>{busy ? 'Salvando...' : editingRound ? 'Salvar minha correção' : pendingRound && myRoundSubmitted ? 'Aguardando o outro jogador' : 'Confirmar minha pontuação'}</button>
        </form>
        <p className="hint">{pendingRound && myRoundSubmitted ? 'Sua pontuação já foi registrada. Aguardando o outro jogador.' : 'Você registra apenas sua pontuação. O total é calculado automaticamente.'}</p>
      </section> : <div className="waiting-status">Aguardando o segundo jogador entrar na partida.</div>}

      {showHistory && <section className="history">
        <div className="section-heading"><div><p className="eyebrow">ACOMPANHAMENTO</p><h2>Rodadas</h2></div><span className="round-count">{game.rounds.length}</span></div>
        {game.rounds.length === 0 ? (
          <div className="empty">As pontuações lançadas aparecerão aqui.</div>
        ) : (
          <div className="round-list">
            {[...game.rounds].reverse().map((round) => (
              <article className={editingRound?.id === round.id ? 'round-row active' : 'round-row'} key={round.id}>
                <span className="round-number">{String(round.round_number).padStart(2, '0')}</span>
                <div className="round-values"><strong>{round.player_one_score > 0 ? '+' : ''}{round.player_one_score}</strong><span>×</span><strong>{round.player_two_score > 0 ? '+' : ''}{round.player_two_score}</strong>{displayRoundNote(round.note) && <small>{displayRoundNote(round.note)}</small>}</div>
                {!['Jogo de cartas', 'Monte esgotado'].includes(round.note) && <div className="round-actions"><button aria-label="Editar rodada" onClick={() => editRound(round)}>Editar</button><button aria-label="Excluir rodada" onClick={() => deleteRound(round)}>Excluir</button></div>}
              </article>
            ))}
          </div>
        )}
      </section>}

      {error && <p className="error">{error}</p>}
      {!showCards && <footer className="footer"><span>{myName} · pontuação individual sincronizada</span><button onClick={() => refreshGame().catch((err) => setError(err.message))}>Atualizar</button></footer>}
    </main>
  )
}

function PlayingCard({ card, small = false }) {
  const rank = card.rank === 'JOKER' ? 'COR' : card.rank
  const suit = { hearts: '♥', diamonds: '♦', clubs: '♣', spades: '♠', joker: '★' }[card.suit] || ''
  const red = card.suit === 'hearts' || card.suit === 'diamonds' || card.suit === 'joker'
  return <span className={'playing-card ' + (red ? 'red ' : '') + (small ? 'small' : '')}><b>{rank}</b><i>{suit}</i></span>
}

export default App