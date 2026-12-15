(setq *Held NIL  *Shown NIL  *Diff NIL)

(de vsClock (Ts)
   (let S (% Ts 86400)
      (pack (pad 2 (/ S 3600)) ":" (pad 2 (/ (% S 3600) 60))) ) )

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
                  (let (O (++ Old)  N (++ New)  F (vsChanges O N))
                     (when F
                        (link (cons 2 K (car N) F)) ) )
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
