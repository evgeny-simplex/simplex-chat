#ifndef SIMPLEX_SOLVER_H
#define SIMPLEX_SOLVER_H

#ifdef __cplusplus
extern "C" {
#endif

#define SIMPLEX_SOLVER_REQUIRED (-1.0)
#define SIMPLEX_SOLVER_STRONG 1000000.0
#define SIMPLEX_SOLVER_NATURAL 10000.0
#define SIMPLEX_SOLVER_MEDIUM 1000.0
#define SIMPLEX_SOLVER_WEAK 1.0

typedef struct simplex_solver simplex_solver;

simplex_solver *simplex_solver_new(int capacity);
void simplex_solver_free(simplex_solver *s);
int simplex_solver_var(simplex_solver *s);
int simplex_solver_add(simplex_solver *s, int count, const int *vars, const double *coefs, double constant, int op, double strength);
void simplex_solver_edit(simplex_solver *s, int var, double strength);
void simplex_solver_suggest(simplex_solver *s, int var, double value);
void simplex_solver_update(simplex_solver *s);
double simplex_solver_value(const simplex_solver *s, int var);

#ifdef __cplusplus
}
#endif

#endif
