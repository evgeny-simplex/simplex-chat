#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#include <stdlib.h>
#include <string.h>
#include "host.h"

typedef struct {
  uint32_t argument, value;
} Test;

static void load(sandbox *session, void *argument)
{
  Test *call = argument;

  call->value = w2c_image_load(&session->instance, call->argument);
}

static void spin(sandbox *session, void *argument)
{
  (void)argument;
  w2c_image_spin(&session->instance);
}

static void tree(sandbox *session, void *argument)
{
  Test *call = argument;

  call->value = w2c_image_tree(&session->instance, call->argument);
}

static void grow(sandbox *session, void *argument)
{
  Test *call = argument;

  call->value = w2c_image_grow(&session->instance, call->argument);
}

typedef struct {
  uint32_t pages, from, value, size;
} Scribble;

static void scribble(sandbox *session, void *argument)
{
  Scribble *call = argument;

  call->size = w2c_image_scribble(&session->instance, call->pages, call->from, call->value);
}

static void nothing(sandbox *session, void *argument)
{
  (void)session;
  (void)argument;
}

typedef struct {
  uint32_t address, length, format, width, height, count;
  const uint8_t *data;
  sandbox_header header;
  const sandbox_prepare_request *requests;
  sandbox_prepared *prepared;
  int status;
} Placed;

static void place(sandbox *session, const Placed *placed)
{
  if (placed->length && host_in_memory(session, placed->address, placed->length))
    memcpy(session->env.memory.data + placed->address, placed->data, placed->length);
}

static void read_placed_header(sandbox *session, void *argument)
{
  Placed *placed = argument;

  place(session, placed);
  placed->status = host_read_header(session, placed->address, &placed->header);
}

static int run_test(const sandbox_limits *limits, size_t size, Call call, void *argument, char *message)
{
  sandbox *session;
  int status = host_start(limits, size, NULL, NULL, call, argument, &session);

  message[0] = 0;
  if (session)
    memcpy(message, session->message, SANDBOX_MESSAGE_SIZE);
  sandbox_close(session);
  return status;
}

int sandbox_load(const sandbox_limits *limits, uint32_t address, uint32_t *value, char *message)
{
  Test test = {address, 0};
  int status = run_test(limits, 0, load, &test, message);

  *value = test.value;
  return status;
}

int sandbox_spin(const sandbox_limits *limits, char *message)
{
  Test test = {0, 0};

  return run_test(limits, 0, spin, &test, message);
}

int sandbox_tree(const sandbox_limits *limits, uint32_t depth, uint32_t *value, char *message)
{
  Test test = {depth, 0};
  int status = run_test(limits, 0, tree, &test, message);

  *value = test.value;
  return status;
}

int sandbox_grow(const sandbox_limits *limits, uint32_t iterations, uint32_t *pages, char *message)
{
  Test test = {iterations, 0};
  int status = run_test(limits, 0, grow, &test, message);

  *pages = test.value;
  return status;
}

int sandbox_trap_after_failures(const sandbox_limits *limits, const uint8_t *data, size_t size, char *message)
{
  Probe probing = {0};
  Test growth = {0, 0}, beyond = {UINT32_MAX, 0};
  sandbox *session;
  int status = host_start(limits, size, host_read_memory, (void *)data, host_probe, &probing, &session);

  message[0] = 0;
  if (status == 0 && (status = host_guarded(session, grow, &growth)) == 0)
    status = host_guarded(session, load, &beyond);
  if (session)
    memcpy(message, session->message, SANDBOX_MESSAGE_SIZE);
  sandbox_close(session);
  return status;
}

int sandbox_read_header(const sandbox_limits *limits, uint32_t address, const uint8_t *data, uint32_t length, sandbox_header *header, char *message)
{
  Placed placed = {.address = address, .length = length, .data = data};
  int status = run_test(limits, 0, read_placed_header, &placed, message);

  *header = placed.header;
  return status ? status : placed.status;
}

static void read_placed_start(sandbox *session, void *argument)
{
  Placed *placed = argument;
  sandbox_frames frames = {0};

  place(session, placed);
  session->header.width = placed->width;
  session->header.height = placed->height;
  placed->status = host_read_start(session, placed->address, &frames);
}

int sandbox_read_start(const sandbox_limits *limits, uint32_t width, uint32_t height, uint32_t address, const uint8_t *data, uint32_t length,
                       char *message)
{
  Placed placed = {.address = address, .length = length, .width = width, .height = height, .data = data};
  int status = run_test(limits, 0, read_placed_start, &placed, message);

  return status ? status : placed.status;
}

static void read_placed_frame(sandbox *session, void *argument)
{
  Placed *placed = argument;
  uint8_t *pixels;
  uint32_t duration;

  host_leave_module(session);
  pixels = malloc((size_t)placed->width * placed->height * 4 + 1);
  place(session, placed);
  session->frame_width = placed->width;
  session->frame_height = placed->height;
  placed->status = pixels ? host_read_frame(session, placed->address, placed->format, pixels, (size_t)placed->width * 4, &duration) : SANDBOX_OUT_OF_MEMORY;
  free(pixels);
  host_enter_module(session);
}

int sandbox_read_frame(const sandbox_limits *limits, uint32_t width, uint32_t height, uint32_t address, const uint8_t *data, uint32_t length,
                       char *message)
{
  Placed placed = {.address = address, .length = length, .format = PIXELS_BGRA, .width = width, .height = height, .data = data};
  int status = run_test(limits, 0, read_placed_frame, &placed, message);

  return status ? status : placed.status;
}

static void read_placed_prepared(sandbox *session, void *argument)
{
  Placed *placed = argument;

  place(session, placed);
  placed->status = host_read_prepared(session, placed->address, placed->count, placed->requests, placed->prepared);
}

int sandbox_read_prepared(const sandbox_limits *limits, uint32_t count, uint32_t max_size, uint32_t address, const uint8_t *data, uint32_t length,
                          uint32_t *size, char *output_message, char *message)
{
  const sandbox_prepare_request requests[SANDBOX_MAX_PREPARED] = {{PREPARE_JPEG, max_size}, {PREPARE_DATA_URI, max_size}};
  sandbox_prepared prepared[SANDBOX_MAX_PREPARED];
  Placed placed = {.address = address, .length = length, .count = count, .data = data, .requests = requests, .prepared = prepared};
  int status;

  memset(prepared, 0, sizeof(prepared));
  status = run_test(limits, 0, read_placed_prepared, &placed, message);
  *size = prepared[0].size;
  memcpy(output_message, prepared[0].message, SANDBOX_MESSAGE_SIZE);
  return status ? status : placed.status;
}

int sandbox_load_replaced(const sandbox_limits *limits, uint32_t replaced, char *message)
{
  Test test = {0, 0};
#ifdef _WIN32
  (void)replaced;
  return run_test(limits, 0, load, &test, message);
#else
  const int signal = replaced == 0 ? DEADLINE_SIGNAL : replaced == 1 ? SIGSEGV : SIGBUS;
  struct sigaction other, saved;
  int status;

  if (!host_run_watchdog() || !host_handle_faults())
    return SANDBOX_OUT_OF_MEMORY;
  memset(&other, 0, sizeof(other));
  other.sa_handler = SIG_IGN;
  sigemptyset(&other.sa_mask);
  if (sigaction(signal, &other, &saved) != 0)
    return SANDBOX_INVALID_ARGUMENT;
  status = run_test(limits, 0, load, &test, message);
  sigaction(signal, &saved, NULL);
  return status;
#endif
}

typedef struct {
  w2c_image instance;
  uint8_t *memory;
  wasm_rt_funcref_t *table;
} Fresh;

static int check_failed(char *message, const char *check)
{
  strncpy(message, check, SANDBOX_MESSAGE_SIZE - 1);
  message[SANDBOX_MESSAGE_SIZE - 1] = 0;
  return SANDBOX_INVALID_OUTPUT;
}

static size_t table_size(const w2c_image *instance)
{
  return (size_t)instance->w2c_T0.size * sizeof(*instance->w2c_T0.data);
}

static int scribbled(const sandbox_limits *limits, uint32_t pages, Fresh *fresh, char *message)
{
  const size_t initial = sandbox_initial_memory();
  Scribble canary = {pages, 0, 0xA5, 0};
  sandbox *session;
  int status = host_start(limits, 0, NULL, NULL, nothing, NULL, &session);

  if (status == 0) {
    fresh->instance = session->instance;
    fresh->memory = malloc(initial);
    fresh->table = malloc(table_size(&session->instance));
    if (fresh->memory && fresh->table) {
      memcpy(fresh->memory, session->env.memory.data, initial);
      memcpy(fresh->table, session->instance.w2c_T0.data, table_size(&session->instance));
      status = host_guarded(session, scribble, &canary);
    } else {
      status = SANDBOX_OUT_OF_MEMORY;
    }
  }
  if (session)
    memcpy(message, session->message, SANDBOX_MESSAGE_SIZE);
  sandbox_close(session);
  if (status == 0 && canary.size != initial / WASM_DEFAULT_PAGE_SIZE + pages)
    return check_failed(message, "the canary call did not grow the memory");
  return status;
}

static const char *reset_differs(const sandbox *session, const Fresh *fresh)
{
  const size_t initial = sandbox_initial_memory(), stack = fresh->instance.w2c_0x5F_stack_pointer;
  const uint8_t *data = session->env.memory.data;
  size_t i;

  if (session->env.memory.size != initial || session->env.memory.pages != initial / WASM_DEFAULT_PAGE_SIZE)
    return "the memory size differs from a new instance's";
  for (i = 0; i < stack; i++)
    if (data[i] != 0 && data[i] != fresh->memory[i])
      return "a byte of the stack is neither zero nor a new instance's";
  if (memcmp(data + stack, fresh->memory + stack, initial - stack) != 0)
    return "the memory above the stack differs from a new instance's";
  if (memcmp(&session->instance, &fresh->instance, sizeof(fresh->instance)) != 0)
    return "the instance differs from a new instance's";
  if (session->instance.w2c_env_instance != &session->env || session->instance.w2c_wasi__snapshot__preview1_instance != &session->wasi ||
      session->instance.w2c_env_memory != &session->env.memory)
    return "the instance points outside its sandbox";
  if (memcmp(session->instance.w2c_T0.data, fresh->table, table_size(&session->instance)) != 0)
    return "the table differs from a new instance's";
  return NULL;
}

static const char *grown_pages_differ(sandbox *session, uint32_t pages, int *status)
{
  const uint32_t initial = (uint32_t)sandbox_initial_memory();
  Scribble growth = {pages, UINT32_MAX, 0, 0};
  Test first = {initial, 1}, last = {initial + (pages - 1) * WASM_DEFAULT_PAGE_SIZE, 1};

  if (host_guarded(session, load, &first) != SANDBOX_TRAP || session->trap != WASM_RT_TRAP_OOB)
    return "a page grown before the reset is accessible";
  if ((*status = host_guarded(session, scribble, &growth)) != 0 || (*status = host_guarded(session, load, &first)) != 0 ||
      (*status = host_guarded(session, load, &last)) != 0)
    return NULL;
  return first.value == 0 && last.value == 0 ? NULL : "a page grown again after the reset is not zero";
}

static int reused_as_fresh(const sandbox_limits *limits, uint32_t pages, const Fresh *fresh, char *message)
{
  const uint32_t instances = host_instances();
  const char *differs = NULL;
  sandbox *session;
  int status = host_start(limits, 0, NULL, NULL, nothing, NULL, &session);

  if (status == 0)
    differs = host_instances() != instances ? "the second call took a new instance" : reset_differs(session, fresh);
  if (status == 0 && !differs)
    differs = grown_pages_differ(session, pages, &status);
  if (session)
    memcpy(message, session->message, SANDBOX_MESSAGE_SIZE);
  sandbox_close(session);
  return differs ? check_failed(message, differs) : status;
}

int sandbox_pool_reset(const sandbox_limits *limits, uint32_t pages, char *message)
{
  Fresh fresh = {0};
  int status = scribbled(limits, pages, &fresh, message);

  if (status == 0)
    status = reused_as_fresh(limits, pages, &fresh, message);
  free(fresh.memory);
  free(fresh.table);
  return status;
}

static const char *called(const sandbox_limits *limits, Call call, void *argument, int reuse, int expected)
{
  const uint32_t instances = host_instances();
  sandbox *session;
  const int status = host_start(limits, 0, NULL, NULL, call, argument, &session);
  const int reused = host_instances() == instances;

  sandbox_close(session);
  if (reused != reuse)
    return reuse ? "a call took a new instance after a normal end" : "a call reused an instance";
  return status == expected ? NULL : "a call ended with another status";
}

static const char *grown_to(const sandbox_limits *limits, uint32_t pages, int reuse)
{
  const uint32_t initial = (uint32_t)wasm2c_image_min_env_memory;
  Scribble growth = {pages - initial, UINT32_MAX, 0, 0};
  const char *differs = called(limits, scribble, &growth, reuse, 0);

  return differs ? differs : growth.size == pages ? NULL : "a call grew to another limit";
}

static uint32_t pages_of(const sandbox_limits *limits)
{
  return (uint32_t)(limits->memory_limit / WASM_DEFAULT_PAGE_SIZE);
}

int sandbox_pool_limits(const sandbox_limits *picked, const sandbox_limits *others, const sandbox_limits *short_deadline, const sandbox_limits *prepare,
                        uint64_t *spin_ns, char *message)
{
  const uint32_t initial = (uint32_t)wasm2c_image_min_env_memory;
  Scribble beyond = {pages_of(others) - initial + 1, UINT32_MAX, 0, 0};
  const uint64_t started = sandbox_now_ns();
  const char *differs;

  message[0] = 0;
  if ((differs = grown_to(picked, pages_of(picked), 0)) || (differs = grown_to(others, pages_of(others), 1)) ||
      (differs = grown_to(picked, pages_of(picked), 1)) || (differs = called(others, scribble, &beyond, 1, 0)) ||
      (differs = beyond.size == initial ? NULL : "a call grew beyond its limit") || (differs = called(others, nothing, NULL, 0, 0)))
    return check_failed(message, differs);
  if ((differs = called(short_deadline, spin, NULL, 1, SANDBOX_DEADLINE)))
    return check_failed(message, differs);
  *spin_ns = sandbox_now_ns() - started;
  if ((differs = called(others, nothing, NULL, 0, 0)) || (differs = called(prepare, nothing, NULL, 0, 0)) || (differs = called(prepare, nothing, NULL, 0, 0)) ||
      (differs = called(others, nothing, NULL, 1, 0)))
    return check_failed(message, differs);
  return 0;
}
