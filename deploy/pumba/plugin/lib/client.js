import React from 'react'

const text = {
  en: {
    title: 'Pumba updates', installed: 'Installed version', candidate: 'Available version',
    checking: 'Checking for an update…', up_to_date: 'Pumba is up to date.',
    available: 'A verified stable release is available.', manual_migration: 'Timon requires a manual migration for this release.',
    waiting: 'Waiting for running missions to finish.', review: 'This version needs your review.',
    deploying: 'Testing and deploying the update…', failed: 'The update check or deployment failed.',
    unavailable: 'The updater status is unavailable.', release: 'GitHub release notes',
    approve: 'Review approval on GitHub', hash: 'Package SHA-256', checked: 'Last checked',
    waiting_for_stable: 'Waiting for Timon to publish a verified stable release.',
  },
  fr: {
    title: 'Mises à jour de Pumba', installed: 'Version installée', candidate: 'Version disponible',
    checking: 'Recherche de mise à jour…', up_to_date: 'Pumba est à jour.',
    available: 'Une version stable vérifiée est disponible.', manual_migration: 'Timon exige une migration manuelle pour cette version.',
    waiting: 'En attente de la fin des missions en cours.', review: 'Cette version demande ton accord.',
    deploying: 'Test et déploiement de la mise à jour…', failed: 'La vérification ou le déploiement a échoué.',
    unavailable: 'Le statut de la mise à jour est indisponible.', release: 'Notes de version sur GitHub',
    approve: 'Valider cette version sur GitHub', hash: 'SHA-256 du paquet', checked: 'Dernière vérification',
    waiting_for_stable: 'En attente d’une version stable vérifiée par Timon.',
  },
}

const h = React.createElement
const approval = 'https://github.com/Moonatique/pumba/edit/hakuna-matata/deploy/pumba/approved-release.json'
const strings = () => text[document.documentElement.lang.split('-')[0]] ?? text.en

export function apply(ctx) {
  function Updates() {
    const t = strings()
    const [status, setStatus] = React.useState({ phase: 'checking' })
    React.useEffect(() => {
      let active = true
      let previousVersion
      let timer
      async function refresh() {
        try {
          const response = await ctx.api('status', { cache: 'no-store' })
          if (!response.ok) throw new Error('Status unavailable')
          const next = await response.json()
          if (!active) return
          if (previousVersion && next.installed && next.installed !== previousVersion) {
            window.location.reload()
            return
          }
          if (next.installed) previousVersion = next.installed
          setStatus(next)
        } catch {
          if (active) setStatus((current) => current.phase === 'deploying' ? current : { phase: 'unavailable' })
        }
        if (active) timer = setTimeout(refresh, 8000)
      }
      void refresh()
      return () => { active = false; clearTimeout(timer) }
    }, [])
    const release = /^\d+\.\d+\.\d+$/.test(status.candidate ?? '')
      ? 'https://github.com/ai-timon/timon/releases/tag/v' + status.candidate
      : null
    return h('main', { style: { maxWidth: 680, margin: '0 auto', padding: 32, overflowWrap: 'anywhere' } },
      h('h1', null, t.title),
      h('p', { role: 'status' }, t[status.phase] ?? t.unavailable),
      status.installed && h('p', null, t.installed, ' · ', status.installed),
      release && h('p', null, t.candidate, ' · ', status.candidate, ' · ',
        h('a', { href: release, target: '_blank', rel: 'noreferrer' }, t.release)),
      status.checked && h('p', null, t.checked, ' · ', new Date(status.checked).toLocaleString()),
      status.phase === 'review' && h(React.Fragment, null,
        h('ul', null, ...(status.warnings ?? []).map((warning, index) => h('li', { key: index }, warning))),
        h('p', null, t.hash, ' · ', status.digest),
        h('a', { href: approval, target: '_blank', rel: 'noreferrer' }, t.approve)))
  }
  function Nav() {
    return h('a', { href: '/pumba-updates' }, strings().title)
  }
  const page = ctx.slots.register({ slot: 'page', key: '/pumba-updates' }, Updates)
  const nav = ctx.slots.register({ slot: 'nav.item' }, Nav)
  return () => { nav(); page() }
}
