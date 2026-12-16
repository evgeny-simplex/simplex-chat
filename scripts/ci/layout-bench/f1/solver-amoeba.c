#define AM_STATIC_API
#define AM_USE_DOUBLE
#include "amoeba.h"

#include <stdlib.h>

#include "solver.h"

struct sv_solver {
  am_Solver *solver;
  am_Id *ids;
  am_Num *values;
  int count, capacity;
};

sv_solver *sv_new(int capacity) {
  sv_solver *s = calloc(1, sizeof *s);
  if (s == NULL) return NULL;
  s->solver = am_newsolver(NULL, NULL);
  s->ids = calloc((size_t)capacity, sizeof *s->ids);
  s->values = calloc((size_t)capacity, sizeof *s->values);
  s->capacity = capacity;
  if (s->solver == NULL || s->ids == NULL || s->values == NULL) {
    sv_free(s);
    return NULL;
  }
  return s;
}

void sv_free(sv_solver *s) {
  if (s == NULL) return;
  if (s->solver != NULL) am_delsolver(s->solver);
  free(s->ids);
  free(s->values);
  free(s);
}

int sv_var(sv_solver *s) {
  if (s->count == s->capacity) return -1;
  s->ids[s->count] = am_newvariable(s->solver, &s->values[s->count]);
  return s->count++;
}

int sv_add(sv_solver *s, int count, const int *vars, const double *coefs, double constant, int op, double strength) {
  am_Constraint *c = am_newconstraint(s->solver, strength < 0 ? AM_REQUIRED : (am_Num)strength);
  if (c == NULL) return -1;
  for (int k = 0; k < count; k++) am_addterm(c, s->ids[vars[k]], (am_Num)coefs[k]);
  am_addconstant(c, (am_Num)constant);
  am_setrelation(c, op < 0 ? AM_LESSEQUAL : op > 0 ? AM_GREATEREQUAL : AM_EQUAL);
  if (am_add(c) != AM_OK) {
    am_delconstraint(c);
    return -1;
  }
  return 0;
}

void sv_edit(sv_solver *s, int var, double strength) {
  am_addedit(s->solver, s->ids[var], (am_Num)strength);
}

void sv_suggest(sv_solver *s, int var, double value) {
  am_suggest(s->solver, s->ids[var], (am_Num)value);
}

void sv_update(sv_solver *s) {
  am_updatevars(s->solver);
}

double sv_value(const sv_solver *s, int var) {
  return (double)s->values[var];
}
