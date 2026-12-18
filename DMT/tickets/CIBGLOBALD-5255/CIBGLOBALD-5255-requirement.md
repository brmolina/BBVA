# CIBGLOBALD-5255 - DMT optimización técnica: separación de transacciones para reducir límites de SOQL

Branch name at work: feature/CIBGLOBALD-5255-dmt-optimizacion-tecnica-separacion-de-transacciones-para-reducir-limites-de
(personal PC branch: 5255)

## Description (as written in Jira)

### Objetivo
Revisar y optimizar dos procesos técnicos de DMT para reducir el consumo de SOQL Queries y separar determinadas
operaciones en transacciones independientes, manteniendo toda la funcionalidad existente.
Se busca mejorar el rendimiento y la estabilidad de los procesos de creación y actualización de Lines, eliminando además
esperas innecesarias.

### Situación actual
1. Método createConsolidatedLines – DMT_Line_Helper
Actualmente, el método createConsolidatedLines se ejecuta dentro de la misma transacción que otros procesos de creación o
gestión de líneas, incrementando significativamente el número de SOQL Queries consumidas.
Se requiere estudiar la posibilidad de trasladar su ejecución a una transacción independiente, reduciendo así el riesgo de
alcanzar los límites de Salesforce.
Es especialmente importante revisar todas sus dependencias y procesos asociados para garantizar que el cambio no provoca
pérdidas de funcionalidad ni altera el comportamiento actual.

2. Flow AfterCreateLine – Closed Won y True Delete
Actualmente, el paso automático a Closed Won de las líneas de tipo Treasury Line y Other Lines, así como la ejecución del
proceso de True Delete, se gestionan mediante un Scheduled Path del Flow AfterCreateLine, configurado para ejecutarse un
minuto después.
Esta solución se implementó para separar el procesamiento y reducir el consumo de SOQL Queries en la transacción inicial.
Se requiere analizar si es posible sustituir este mecanismo por una llamada a Apex con ejecución asíncrona en una
transacción independiente, evitando tener que esperar un minuto y manteniendo el comportamiento actual.

### Desarrollo técnico
1. Optimización de createConsolidatedLines
- Analizar las dependencias, llamadas y operaciones realizadas por el método.
- Evaluar su ejecución en una transacción independiente mediante mecanismos asíncronos de Apex, como Queueable, si resulta adecuado.
- Garantizar que se mantiene la correcta creación y relación de las líneas consolidadas.
- Revisar posibles impactos en el orden de ejecución, automatizaciones, errores y procesos posteriores.
- Mantener la lógica actual si se identifican dependencias que impidan separar la transacción de forma segura.

2. Optimización de AfterCreateLine
- Revisar el Scheduled Path que ejecuta los procesos de Closed Won y True Delete tras un minuto.
- Evaluar trasladar ambos procesos a Apex asíncrono para ejecutarlos en transacciones independientes sin una espera fija de un minuto.
- Asegurar que los procesos se ejecutan cuando la información necesaria ya está disponible y confirmada.
- Mantener las condiciones y validaciones actuales de Closed Won para Treasury Lines y Other Lines, así como la lógica existente de True Delete.
- Evitar ejecuciones duplicadas o problemas derivados del cambio de orden de ejecución.

### Resultado esperado
Reducir significativamente el consumo de SOQL Queries en las transacciones principales mediante la separación de procesos,
sin afectar a las funcionalidades existentes.
En el caso de AfterCreateLine, eliminar la espera fija de un minuto cuando sea técnicamente viable, permitiendo ejecutar
Closed Won y True Delete de forma asíncrona lo antes posible tras la creación de la línea.

## Added by the user (2026-12-17), to be approved by Diego
3. Approval snapshot (DMT_ApprovalChangeStep_Handler.updateTaskWithStatus): built from the DMT_ViewController wrapper,
   cached once per transaction, no queries per task / per view (origin: SOQL 101 on Close Task, CIBGLOBALD-4872 analysis;
   fix 1 already in DEV with the placeholder marker ************************FRANCISCO, to become CIBGLOBALD-5255).
4. Renderer framework breach: the queries inside renderHtml (DMT_NBC_OppClientRenderer_GTB / _GTB_Local / _IBF,
   DMT_TreasuryProductsRenderer_MX) move to DMT_ViewController (wrapper).
5. Diego suspects another method that is called repeatedly and repeats many queries itself (to identify).
