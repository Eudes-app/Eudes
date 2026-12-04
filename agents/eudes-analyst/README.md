# Eudes Analyst

Agent conversationnel d'analyse de données construit avec le SDK Agent de
Mistral (`mistralai-agents`), spécialisé dans le développement Swift et le
dépôt [Eudes-app/Eudes](https://github.com/Eudes-app/Eudes). À chaque
invocation, il charge le skill `agent-eudes`
(`01a242b4-2f49-750e-ae43-dd2918301b15`, version 2) et applique ses règles
(skill mémoire, choix du connecteur GitHub, lecture de `AGENTS.md`).
- Connecteurs GitHub attachés : `github_app` (opérations structurées MCP) et
  `github_6c9a` (actions générales du workspace), conformément au skill.

## Développement local

```bash
cd agents/eudes-analyst
uv sync
uv run --env-file .env python main.py   # nécessite MISTRAL_API_KEY dans .env
mistral agents chat                     # chat local avec l'agent du projet
```

## Déploiement géré sur Mistral Cloud

Le projet est déployé en tant que déploiement géré (managed deployment) à
partir du commit poussé sur GitHub :

```bash
mistral agents deploy
```

## Interaction

- Depuis un terminal : `mistral agents chat eudes-analyst`
- Depuis Vibe Code Web : lien « Try the agent » affiché par le déploiement
  (chat.mistral.ai, section managed agents)
- Par programme : `agents.Agent.load_from(agent_name="eudes-analyst")` puis
  `agent.run(...)` ou `agent.start_session()`
- Les sessions du agent déployé sont listées dans Mistral Studio (Managed
  Agents > Agent sessions), avec leurs traces.
