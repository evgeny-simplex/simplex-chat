#include <utility>
#include <vector>

#include <kiwi/kiwi.h>

#include "solver.h"

struct simplex_solver {
  kiwi::Solver solver;
  std::vector<kiwi::Variable> vars;
  int used;
};

extern "C" simplex_solver *simplex_solver_new(int capacity) {
  try {
    simplex_solver *s = new simplex_solver();
    s->vars.resize(static_cast<size_t>(capacity));
    s->used = 0;
    return s;
  } catch (...) {
    return nullptr;
  }
}

extern "C" void simplex_solver_free(simplex_solver *s) {
  delete s;
}

extern "C" int simplex_solver_var(simplex_solver *s) {
  return s->used < static_cast<int>(s->vars.size()) ? s->used++ : -1;
}

extern "C" int simplex_solver_add(simplex_solver *s, int count, const int *vars, const double *coefs, double constant, int op, double strength) {
  try {
    std::vector<kiwi::Term> terms;
    terms.reserve(static_cast<size_t>(count));
    for (int k = 0; k < count; k++) terms.emplace_back(s->vars[static_cast<size_t>(vars[k])], coefs[k]);
    kiwi::Expression expression(std::move(terms), constant);
    kiwi::RelationalOperator relation = op < 0 ? kiwi::OP_LE : op > 0 ? kiwi::OP_GE : kiwi::OP_EQ;
    s->solver.addConstraint(kiwi::Constraint(expression, relation, strength < 0 ? kiwi::strength::required : strength));
    return 0;
  } catch (...) {
    return -1;
  }
}

extern "C" void simplex_solver_edit(simplex_solver *s, int var, double strength) {
  try {
    s->solver.addEditVariable(s->vars[static_cast<size_t>(var)], strength);
  } catch (...) {
  }
}

extern "C" void simplex_solver_suggest(simplex_solver *s, int var, double value) {
  try {
    s->solver.suggestValue(s->vars[static_cast<size_t>(var)], value);
  } catch (...) {
  }
}

extern "C" void simplex_solver_update(simplex_solver *s) {
  try {
    s->solver.updateVariables();
  } catch (...) {
  }
}

extern "C" double simplex_solver_value(const simplex_solver *s, int var) {
  return s->vars[static_cast<size_t>(var)].value();
}
