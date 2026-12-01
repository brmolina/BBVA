---
name: bbva-ans-ticket
description: Decide whether a BBVA ticket needs ANS review (only when a non-DMT component is modified), compute the level with the seven questions, and draft the OGDCIB ANSReview Jira Story in the house format (precedent OGDCIB-7624). Use at planning when a non-DMT component is touched and again at wrap-up.
---

# BBVA ANSReview Story

## 1. Does it apply?

- `DMT_` components are ours: NEVER ANS, never mention it. Calling another team's class without modifying it: no ANS.
- ANS only when we MODIFY a component that is not ours: `DES_` classes, managed-package interfaces
  (`HPGR_Utils implements hpgr.Utils_Itf`), shared triggers (Opportunity.trigger), shared permission sets
  (ConsultationIT), shared Custom Labels, fields on core shared objects (Account, Contact).
- Exception (user, 2026-12-01): granting a new DMT_ class access in ConsultationIT, together with the other sets
  that already grant the screen, needs no ANS warning or draft.
- Source of truth when attached: `Modelo Valoracion ANS Elementos Comunes Salesforce.pdf` (David Díaz Álvarez).

## 2. Seven questions (answer literally, doubt = Sí)

1. ¿Modifica algo existente que puede ser utilizado por otros?
2. ¿Crea algo sobre un objeto, proceso o capacidad compartida?
3. ¿Podría reutilizarse algo existente (en vez de construir algo nuevo)?
4. ¿Lo nuevo podría ser reutilizable por otros proyectos?
5. ¿Puede afectar a seguridad, integraciones, rendimiento o Governor Limits?
6. ¿Puede generar dependencia o colisión con otro desarrollo?
7. ¿La solución introduce un nuevo elemento técnico cuando podría resolverse extendiendo uno existente?

Level: N1 = only question 3 or simple additions (24h laborables) · N2 = one or two Sí, shared logic, not structural
(48-72h, con documentación técnica) · N3 = three or more Sí or structural (limits, shared profiles, global sharing,
core APIs, fields on Account/Contact; 3-5 días + sesión técnica) · N4 = P1 hotfix in production (2-4h, chat + Jira urgente).

## 3. Template (Spanish, NO double quotes)

```
Proyecto: OGDCIB · Tipo: Story · Labels: ANSReview, GDE, N<level> · Vincular con: <TICKET> (relates to)

Título: <Objeto o componente> – <descripción corta del cambio>

Contexto / necesidad funcional
<por qué hace falta el cambio, en prosa, desde el proyecto DMT>

Cambio solicitado
1. <qué se crea / modifica / elimina, con tipo de campo si aplica>
2. ...
<si hay un componente existente que solape: hallazgos (deprecado, semántica, quién lo usa) y la frase:
Se solicita al ANS valorar si procede retirar/eliminar <componente>, previa confirmación de que no existen consumidores, dependencias o usos actuales.>

Elementos afectados
- <objeto común>
- <componente nuevo / modificado>
- <integración / consumidor>
```

## 4. Steps

1. Say it to the user during planning (not buried). Commit message gets
   `Touches common element: <component> - ANS/DMT notification required`.
2. Write the draft to `DMT/tickets/<TICKET>/<TICKET>-ans-review.txt`.
3. Run `python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py ans <file>`. FAIL -> fix and rerun.
4. Show it in a ```text block. Claude never creates the Jira ticket. The change is pending until ANS comments or the
   SLA elapses (silence = approval for N1/N2). At wrap-up re-check the draft against the staged diff.
