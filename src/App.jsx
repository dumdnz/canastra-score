import { useCallback, useEffect, useMemo, useState } from 'react'
import { requireSupabase, supabase } from './lib/supabase'

const STORAGE_KEY = 'canastra-score-session'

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
    if (totals.one === totals.two) return 'Empate'
    return totals.one > totals.two ? game.player_one_name : game.player_two_name
  }
  return null
}

function App() {
  const [session, setSession] = useState(readSession)
  const [game, setGame] = useState(null)
  const [screen, setScreen] = useState(session ? 'loading' : 'home')
  const [playerName, setPlayerName] = useState('')
  const [inviteCode, setInviteCode] = useState(new URLSearchParams(location.search).get('code') || '')
  const [scoreOne, setScoreOne] = useState('')
  const [scoreTwo, setScoreTwo] = useState('')
  const [note, setNote] = useState('')
  const [editingRound, setEditingRound] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [copied, setCopied] = useState(false)

  const totals = useMemo(() => totalsFor(game?.rounds), [game])
  const winner = game ? getWinner(game) : null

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
    const channel = supabase
      .channel(`canastra:${session.gameId}`, { config: { private: false } })
      .on('broadcast', { event: 'game_updated' }, () => {
        refreshGame(session).catch(() => {})
      })
      .subscribe()
    return () => { supabase.removeChannel(channel) }
  }, [session, screen, refreshGame])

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

  async function saveRound(event) {
    event.preventDefault()
    const one = Number(scoreOne)
    const two = Number(scoreTwo)
    if (!Number.isInteger(one) || !Number.isInteger(two)) {
      setError('Informe a pontuação inteira dos dois jogadores.')
      return
    }
    setBusy(true)
    setError('')
    try {
      const client = requireSupabase()
      const args = {
        p_game_id: session.gameId,
        p_player_token: session.token,
        p_player_one_score: one,
        p_player_two_score: two,
        p_note: note.trim() || null,
      }
      const { error: rpcError } = editingRound
        ? await client.rpc('canastra_update_round', { ...args, p_round_id: editingRound.id })
        : await client.rpc('canastra_add_round', args)
      if (rpcError) throw rpcError
      setScoreOne('')
      setScoreTwo('')
      setNote('')
      setEditingRound(null)
      await refreshGame()
    } catch (err) {
      setError(err.message || 'Não foi possível salvar a rodada.')
    } finally {
      setBusy(false)
    }
  }

  function editRound(round) {
    setEditingRound(round)
    setScoreOne(String(round.player_one_score))
    setScoreTwo(String(round.player_two_score))
    setNote(round.note || '')
    window.scrollTo({ top: 0, behavior: 'smooth' })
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
    return <main className="shell centered"><div className="loader" /><p>Carregando partida...</p></main>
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
    <main className="shell game-shell">
      <header className="game-header">
        <div className="brand"><span className="brand-mark">C</span><span>CANASTRA</span></div>
        <button className="text-button" onClick={leaveGame}>Sair</button>
      </header>

      <section className="scoreboard">
        <div className="score-meta"><span>PARTIDA ATÉ 3.000</span><span>RODADA {game.rounds.length + 1}</span></div>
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
        {!game.player_two_name && (
          <div className="invite-panel">
            <p>Convide o segundo jogador para começar.</p>
            <strong>{session.inviteCode}</strong>
            <button className="secondary" onClick={shareInvite}>{copied ? 'Link copiado' : 'Compartilhar convite'}</button>
          </div>
        )}
      </section>

      <section className="entry-card">
        <div className="section-heading">
          <div><p className="eyebrow">NOVA RODADA</p><h2>{editingRound ? `Editar rodada ${editingRound.round_number}` : 'Lançar pontuação'}</h2></div>
          {editingRound && <button className="text-button" onClick={() => { setEditingRound(null); setScoreOne(''); setScoreTwo(''); setNote('') }}>Cancelar</button>}
        </div>
        <form onSubmit={saveRound} className="form-stack">
          <div className="score-inputs">
            <label><span>{game.player_one_name}</span><input type="number" step="1" value={scoreOne} onChange={(e) => setScoreOne(e.target.value)} placeholder="0" required /></label>
            <label><span>{game.player_two_name || 'Jogador 2'}</span><input type="number" step="1" value={scoreTwo} onChange={(e) => setScoreTwo(e.target.value)} placeholder="0" required /></label>
          </div>
          <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={100} placeholder="Observação (opcional)" />
          <button className="primary" type="submit" disabled={busy || !game.player_two_name}>{busy ? 'Salvando...' : editingRound ? 'Salvar correção' : 'Adicionar rodada'}</button>
        </form>
        <p className="hint">Os dois jogadores podem lançar e corrigir qualquer rodada.</p>
      </section>

      <section className="history">
        <div className="section-heading"><div><p className="eyebrow">ACOMPANHAMENTO</p><h2>Rodadas</h2></div><span className="round-count">{game.rounds.length}</span></div>
        {game.rounds.length === 0 ? (
          <div className="empty">As pontuações lançadas aparecerão aqui.</div>
        ) : (
          <div className="round-list">
            {[...game.rounds].reverse().map((round) => (
              <article className={editingRound?.id === round.id ? 'round-row active' : 'round-row'} key={round.id}>
                <span className="round-number">{String(round.round_number).padStart(2, '0')}</span>
                <div className="round-values"><strong>{round.player_one_score > 0 ? '+' : ''}{round.player_one_score}</strong><span>×</span><strong>{round.player_two_score > 0 ? '+' : ''}{round.player_two_score}</strong>{round.note && <small>{round.note}</small>}</div>
                <div className="round-actions"><button aria-label="Editar rodada" onClick={() => editRound(round)}>Editar</button><button aria-label="Excluir rodada" onClick={() => deleteRound(round)}>Excluir</button></div>
              </article>
            ))}
          </div>
        )}
      </section>

      {error && <p className="error">{error}</p>}
      <footer className="footer"><span>Sincronização automática entre os celulares</span><button onClick={() => refreshGame().catch((err) => setError(err.message))}>Atualizar</button></footer>
    </main>
  )
}

export default App