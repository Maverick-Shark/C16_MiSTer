library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1530 is end;
architecture test of tb_c1530 is
    signal clk, restart, wr, play, err, sense_n, level, full : std_logic := '0';
    signal data : std_logic_vector(7 downto 0);
    signal eof : std_logic := '1';
    signal version : std_logic_vector(1 downto 0);
    constant period : time := 10 ns;
begin
    clk <= not clk after period/2;
    dut: entity work.c1530 port map (
        clk32=>clk, restart_tape=>restart, wav_mode=>'0', tap_version=>version,
        host_tap_eof=>eof, host_tap_in=>data, host_tap_wrreq=>wr, tap_fifo_wrfull=>full, tap_fifo_error=>err,
        osd_play_stop_toggle=>play, cass_sense=>sense_n, cass_read=>level,
        cass_write=>'0', cass_motor=>'0', cass_run=>open, ear_input=>'0'
    );
    process
        variable started : time;
        procedure put(value : natural) is
        begin
            data <= std_logic_vector(to_unsigned(value,8)); wr <= '1';
            wait until falling_edge(clk);
        end;
        procedure mount(v : integer) is
        begin
            restart <= '1'; wr <= '0'; play <= '0';
            version <= std_logic_vector(to_unsigned(v,2));
            wait until falling_edge(clk); restart <= '0';
            -- Exercise nonzero header bytes so an alignment error is visible.
            for i in 0 to 19 loop put(160+i); end loop;
        end;
        procedure toggle_play is
        begin
            play <= '1'; wait until falling_edge(clk); play <= '0';
        end;
        procedure start_play is
        begin
            put(0); -- local look-ahead from the uploader
            wr <= '0'; toggle_play;
        end;
        procedure interval(ticks : natural) is
            variable edge_start : time := now;
        begin
            wait on level;
            assert now-edge_start = ticks*32*period
                report "edge interval " & time'image(now-edge_start) & ", expected " &
                       time'image(ticks*32*period) severity failure;
        end;
    begin
        -- A leading 24-bit interval, followed by two ordinary half waves.
        mount(2); put(0); put(16#34#); put(1); put(0); put(1); put(2); start_play;
        wait until level'event;
        interval(16#134#); interval(8); interval(16);
        wait for period;
        assert err='1' report "missing EOF after final pulse" severity failure;

        -- The v1 line spends half of a long extended pulse low.
        mount(1); put(2); put(0); put(16#80#); put(16#09#); put(0); put(1); start_play;
        wait until falling_edge(level); -- initial four-tick lead-in
        wait until rising_edge(level);
        wait until falling_edge(level); -- 16-tick short pulse
        interval(8); interval(8); interval(16#980#/2); interval(16#980#/2);

        -- The overflow code represents a pulse longer than 255 * 8 ticks.
        mount(0); put(0); put(1); start_play;
        wait until falling_edge(level);
        wait until rising_edge(level);
        wait until falling_edge(level);
        interval(1024); interval(1024);

        -- Stop in the middle of the three-byte length and resume at the
        -- same decoding phase and polarity. Paused clocks do not count.
        mount(2); put(0); put(100); put(0); put(0); put(2); start_play;
        wait until level'event; started := now;
        wait until falling_edge(clk);
        toggle_play;
        for i in 1 to 47 loop wait until falling_edge(clk); end loop;
        assert sense_n='1' and level='0' severity failure;
        toggle_play;
        wait until level'event;
        assert now-started=(100*32+48)*period report "pause changed pulse duration" severity failure;
        interval(16);
        wait for period;
        assert err='1' severity failure;

        -- Drain a full FIFO while DDR is stalled, then deliver the rest.
        -- The decoder must keep PLAY asserted and resume on the same byte.
        eof <= '0'; mount(2);
        for i in 1 to 44 loop put(1); end loop;
        wr <= '0'; toggle_play;
        for i in 1 to 43 loop
            wait on level for 10 us;
            assert level'event severity failure;
        end loop;
        wait on level for 10 us;
        assert not level'event and err='0' and sense_n='0' report "temporary underflow ejected tape" severity failure;
        wait until falling_edge(clk);
        put(2); put(0); wr <= '0'; eof <= '1';
        wait until level'event; interval(16);
        wait for period;
        assert err='1' severity failure;

        mount(2); put(0); put(0); put(0); put(0); start_play;
        wait until err='1'; -- zero-cycle extended pulse
        mount(1); put(0); put(1); start_play;
        wait until err='1'; -- truncated three-byte pulse, then remount
        mount(2); put(1); start_play;
        wait until level'event; interval(8);
        report "PASS: TAP v0/v1/v2 timing, final pulse, pause and truncated escape";
        finish;
    end process;
    process
    begin
        wait for 20 ms;
        assert false report "cassette timeout" severity failure;
    end process;
end;
