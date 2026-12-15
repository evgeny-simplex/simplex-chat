//
//  hs_init.h
//  SimpleXChat
//
//  Created by Evgeny on 22/11/2023.
//  Copyright © 2023 SimpleX Chat. All rights reserved.
//

#ifndef hs_init_h
#define hs_init_h

#include <stddef.h>

void haskell_init(void);

void haskell_init_nse(void);

void haskell_init_se(void);

void measure_address_space(const char *process, char *out, size_t size);

#endif /* hs_init_h */
