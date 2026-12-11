-- Simulation model of the registered-output, single-clock Intel FIFO used
-- by c1530. Refuse an incompatible IP configuration.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity scfifo is
    generic (
        add_ram_output_register, intended_device_family : string;
        lpm_numwords : natural;
        lpm_showahead, lpm_type : string;
        lpm_width, lpm_widthu : natural;
        overflow_checking, underflow_checking, use_eab : string
    );
    port (
        aclr, clock : in std_logic;
        data : in std_logic_vector(lpm_width-1 downto 0);
        rdreq, wrreq : in std_logic;
        empty, full : out std_logic;
        q : out std_logic_vector(lpm_width-1 downto 0)
    );
end;

architecture model of scfifo is
    type ram_type is array(0 to lpm_numwords-1) of std_logic_vector(lpm_width-1 downto 0);
    signal ram : ram_type;
    signal r, w : unsigned(lpm_widthu-1 downto 0);
    signal count : integer range 0 to lpm_numwords;
begin
    assert lpm_showahead = "OFF" and add_ram_output_register = "OFF"
        and 2**lpm_widthu = lpm_numwords severity failure;
    empty <= '1' when count=0 else '0';
    full <= '1' when count=lpm_numwords else '0';
    process(clock, aclr)
    begin
        if aclr='1' then
            r <= (others=>'0');
            w <= (others=>'0');
            q <= (others=>'0');
            count <= 0;
        elsif rising_edge(clock) then
            if rdreq='1' and count>0 then
                q <= ram(to_integer(r));
                r <= r+1;
            end if;
            if wrreq='1' and count<lpm_numwords then
                ram(to_integer(w)) <= data;
                w <= w+1;
            end if;
            if wrreq='1' and count<lpm_numwords and (rdreq='0' or count=0) then
                count <= count+1;
            elsif rdreq='1' and count>0 and (wrreq='0' or count=lpm_numwords) then
                count <= count-1;
            end if;
        end if;
    end process;
end;
