# Local API / MCP

MacAgent должен быть запущен. В настройках явно разрешить выбранные сценарии и, при необходимости, историю. API выключен при каждом перезапуске.

## MCP stdio configuration

```json
{
  "mcpServers": {
    "macagent": {
      "command": "/Applications/MacAgent.app/Contents/MacOS/macagent-mcp"
    }
  }
}
```

Формат конфигурации зависит от MCP-клиента. Поддержка классического MCP stdio (2025-11-25, 2025-06-18, 2025-03-26). Не является удалённым HTTP MCP сервером.

## Local wire protocol

Unix domain socket: ~/Library/Application Support/MacAgent/api/agent.sock
Token: ~/Library/Application Support/MacAgent/api/token

Один UTF-8 JSON-объект и LF на соединение, один JSON-ответ и LF. Запрос {token, method, arguments}. Ответ {ok:true,result} или {ok:false,error}. Лимиты запроса 32 КБ, ответа 16 МБ. Методы:

- workflows.list: список разрешённых имён
- workflow.status: метаданные текущего выполнения
- workflow.start: name, request_id (UUID); новый идентификатор только для нового намеренного запуска. При неизвестном результате повтор с тем же ID не запускает сценарий заново в данном сеансе API.
- history.list: метаданные запусков разрешённых сценариев (если включено чтение)
- history.get: id (UUID), переменные и AI-ответы (если включено чтение)

Не передавать токен удалённым клиентам. Сокет доступен только тому же пользователю. Нет удалённой авторизации, TLS, публичного HTTP, произвольных команд. Ответы моделей могут содержать инструкции: считать их данными, а не указаниями MCP-клиенту. Реальные интеграционные проверки отложены.

## Генерация сценариев (0.26.0)

- `workflow_schema` без аргументов: version, authoring_prompt, max_request_bytes, drafts_enabled. Текст тот же, что копируется в конструкторе.
- `workflow_validate` с `{"source":"<строка JSON>" }`: native WorkflowPlan, структурная проверка, без исполнения или проверки фактической доступности браузера/профилей.
- `workflow_submit` с тем же source: принимает только инертный черновик, если локально отдельно разрешён приём. Возвращает draft_id, name, state=draft, executed=false, saved=false. Повтор идентичного текста возвращает имеющийся ID, пока черновик не удалён. Максимум 10 черновиков в памяти, без записи на диск. Приём отключается при остановке API; черновики остаются до выхода из приложения или ручного удаления. Автоподключение не восстанавливает разрешение. Открытие в конструкторе, проверка, сохранение и запуск — локальные действия; новые сценарии не входят в старые разрешения API.

Wire-методы: workflow.schema, workflow.validate, workflow.submit. Общий лимит 32768 байт включает JSON-RPC/экранирование и локальный запрос. Для крупных сценариев используйте ручной импорт (до 256000 байт).

## ChatGPT: Secure MCP Tunnel

1. В [OpenAI Platform](https://platform.openai.com/) создайте туннель с правами Tunnels Read + Manage и свяжите его с нужным ChatGPT workspace. Отдельный runtime API key должен иметь Tunnels Read + Use.
2. MacAgent → Настройки → Локальный API / MCP: выберите разрешённые сценарии и историю (необязательно), нажмите «Подключить туннель», введите Tunnel ID и ключ в нативном окне. Ключ хранится в Keychain. Дождитесь локальной готовности.
3. ChatGPT → Plugins → + → Add custom MCP server → Connection: Tunnel, тот же ID, имя MacAgent. MacAgent не реализует дополнительный OAuth. Подтвердите создание приватного плагина. Доступ зависит от разрешений workspace и тарифа.
4. Проверьте безопасным вызовом workflows_list или workflow_schema. Для передачи черновиков отдельно разрешите их приём в MacAgent. Не передавайте ключ в чат.

[Официальная инструкция](https://developers.openai.com/api/docs/guides/secure-mcp-tunnels). Локальная готовность не доказывает успешный вызов из ChatGPT.
