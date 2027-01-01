/* 128-bit unsigned division, which clang may call and Microsoft's libraries don't have */
typedef unsigned __int128 u128;
u128 __udivti3(u128 n, u128 d)
{
    u128 q = 0, r = 0;
    for (int i = 127; i >= 0; --i)
    {
        int carry = (int)(r >> 127);
        r = (r << 1) | ((n >> i) & 1);
        if (carry || r >= d) { r -= d; q |= (u128)1 << i; }
    }
    return q;
}
