package chat.simplex.spike;

final class Native {
  static {
    System.loadLibrary("spike");
  }

  static final int ROOT = 1;
  static final int KIND_TEXT = 1;
  static final int OP_CREATE = 1, OP_DROP = 2, OP_MOVE = 3, OP_FRAME = 4, OP_CHILDREN = 5, OP_PAINT = 6, OP_A11Y = 7, OP_INPUT = 8, OP_LIST = 9;
  static final int EV_TAP = 64, EV_ACTION = 65, EV_RANGE = 66, EV_COMMAND = 67;
  static final int CMD_BURST = 1, CMD_CHURN = 2, CMD_REPORT = 4;
  static final int WIDTH_EXACTLY = 0, WIDTH_UNBOUNDED = 2;

  private Native() {}

  static native void layoutLoop(LayoutSide side, float density, float widthDp, boolean haskell);

  static native int event(int op, int node, int a, int b);

  static native void stop();

  static native void report();
}
