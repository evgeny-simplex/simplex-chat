(setq *Held NIL  *Shown NIL  *Diff NIL)

(de vsClock (Ts)
   (let (S (% Ts 86400)  H (/ S 3600)  M (/ (% S 3600) 60))
      (pack
         (char (+ 48 (/ H 10)))
         (char (+ 48 (% H 10)))
         ":"
         (char (+ 48 (/ M 10)))
         (char (+ 48 (% M 10))) ) ) )

(de vsRender (I)
   (let L (cddddr I)
      (list (car I) (cadr I) (vsClock (caddr I)) (cadddr I) (car L) (cadr L) (caddr L)) ) )

(de vsChanges (O N)
   (make
      (for F 6
         (setq O (cdr O)  N (cdr N))
         (unless (= (car O) (car N))
            (link F (car N)) ) ) ) )

(de vsDiffRows (Old New)
   (let K 0
      (make
         (while (or Old New)
            (cond
               ((or (not New) (and Old (< (caar Old) (caar New))))
                  (link (list 3 K (car (++ Old)))) )
               ((or (not Old) (< (caar New) (caar Old)))
                  (link (cons 1 K (++ New)))
                  (inc 'K) )
               (T
                  (let (O (++ Old)  N (++ New))
                     (unless (= O N)
                        (link (cons 2 K (car N) (vsChanges O N))) ) )
                  (inc 'K) ) ) ) ) ) )

(de vsStep (Held Reset)
   (setq *Held Held)
   (let Rows (mapcar vsRender (tail 60 Held))
      (setq
         *Diff (vsDiffRows (unless Reset *Shown) Rows)
         *Shown Rows )
      (length *Diff) ) )

(de vsAddReaction (E Lst)
   (let P (assoc E Lst)
      (if P
         (mapcar '((X) (if (== X P) (cons E (inc (cdr X))) X)) Lst)
         (append Lst (cons (cons E 1))) ) ) )

(de vsParse @
   (====)
   0 )

(de vsId (X) X)

(de vsClockPad (Ts)
   (let S (% Ts 86400)
      (pack (pad 2 (/ S 3600)) ":" (pad 2 (/ (% S 3600) 60))) ) )

(de vsProfile (N)
   (let (Vis (tail 60 *Held)  Rows (mapcar vsRender Vis)  Rows2 (mapcar vsRender Vis)  Ts (list (usec)))
      (do N (mapcar vsRender Vis))
      (push 'Ts (usec))
      (do N (for I Vis (vsClock (caddr I))))
      (push 'Ts (usec))
      (do N (vsDiffRows Rows Rows2))
      (push 'Ts (usec))
      (do N (vsDiffRows NIL Rows))
      (push 'Ts (usec))
      (do N (for I Vis (vsId I)))
      (push 'Ts (usec))
      (do N (for I Vis I))
      (push 'Ts (usec))
      (do N (for I Vis (pack "08" ":" "05")))
      (push 'Ts (usec))
      (do N (for I Vis (assoc (car I) *Held)))
      (push 'Ts (usec))
      (do N (for I Vis (cdr I)))
      (push 'Ts (usec))
      (do N (for I Vis (chop 8)))
      (push 'Ts (usec))
      (do N (for I Vis (need 2 (chop 8) "0")))
      (push 'Ts (usec))
      (do N (for I Vis (pad 2 8)))
      (push 'Ts (usec))
      (do N (for I Vis (= "08:05" "08:06")))
      (push 'Ts (usec))
      (do N (for I Vis (vsChanges I I)))
      (push 'Ts (usec))
      (do N (for I Vis (vsClockPad (caddr I))))
      (push 'Ts (usec))
      (do N (mapc = Rows Rows2))
      (push 'Ts (usec))
      (let L (flip Ts)
         (conc
            (make
               (while (cdr L)
                  (link (- (cadr L) (car L)))
                  (pop 'L) ) )
            (list (if (find '((I) (<> (vsClock (caddr I)) (vsClockPad (caddr I)))) Vis) 0 1)) ) ) ) )

(de vsOpen (Items)
   (====)
   (vsStep Items T) )

(de vsNew (Item)
   (====)
   (vsStep (tail 200 (conc *Held (cons Item)))) )

(de vsStatus (Id S)
   (====)
   (when (assoc Id *Held)
      (set (cdddr @) S) )
   (vsStep *Held) )

(de vsReact (Id E)
   (====)
   (when (assoc Id *Held)
      (let C (cdr (cddddr @))
         (set C (vsAddReaction E (car C))) ) )
   (vsStep *Held) )

(de vsEdit (Id Txt)
   (====)
   (when (assoc Id *Held)
      (set (cddddr @) Txt) )
   (vsStep *Held) )

(de vsUp (Items)
   (====)
   (vsStep (head 200 (conc Items *Held))) )

(de vsDown (Items)
   (====)
   (vsStep (tail 200 (conc *Held Items))) )
